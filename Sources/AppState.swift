import Foundation
import QuillAudioFormatCore
import QuillAudioLevelCore
import QuillNoteUI
import Combine
import AppKit
import AVFoundation
import CoreAudio
import ServiceManagement
import ApplicationServices
import ScreenCaptureKit
import Speech
import EventKit
import os.log
import QuillAITextCore
import QuillUserIssueCore
import QuillSummaryFormatCore
import QuillSummaryGenerationCore
import QuillProviderCore
import QuillNoteCore
import QuillNoteSyncCore
import QuillNoteUI
private let recordingLog = OSLog(subsystem: "com.woosublee.quill", category: "Recording")
private let calendarLog = OSLog(subsystem: "com.woosublee.quill", category: "Calendar")

extension AIProcessingFeature {
    var modelFeature: AIModelFeature {
        switch self {
        case .postProcessing: .postProcessing
        case .context: .contextCapture
        case .meetingSummary: .meetingSummary
        }
    }
}

extension AIProcessingBackendChoice {
    var capabilities: AIModelCapabilities {
        switch self {
        case .cloud(let modelID):
            ModelConfiguration.capabilities(for: modelID)
        case .localAI(let modelID):
            LocalAIModelCatalog.capabilities(for: modelID)
                ?? .none
        }
    }
}

func isAIProcessingChoiceCompatible(
    _ choice: AIProcessingBackendChoice,
    for feature: AIProcessingFeature
) -> Bool {
    guard choice.capabilities.supports(feature.modelFeature) else { return false }
    return feature != .context || choice.capabilities.modalities.contains(.image)
}

struct VoiceMacro: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var command: String
    var payload: String
}

struct PrecomputedMacro {
    let original: VoiceMacro
    let normalizedCommand: String
}

private struct PreservedPasteboardEntry {
    let type: NSPasteboard.PasteboardType
    let value: Value

    enum Value {
        case string(String)
        case propertyList(Any)
        case data(Data)
    }
}

private struct PreservedPasteboardItem {
    let entries: [PreservedPasteboardEntry]

    init(item: NSPasteboardItem) {
        self.entries = item.types.compactMap { type in
            if let string = item.string(forType: type) {
                return PreservedPasteboardEntry(type: type, value: .string(string))
            }
            if let propertyList = item.propertyList(forType: type) {
                return PreservedPasteboardEntry(type: type, value: .propertyList(propertyList))
            }
            if let data = item.data(forType: type) {
                return PreservedPasteboardEntry(type: type, value: .data(data))
            }
            return nil
        }
    }

    func makePasteboardItem() -> NSPasteboardItem {
        let item = NSPasteboardItem()
        for entry in entries {
            switch entry.value {
            case .string(let string):
                item.setString(string, forType: entry.type)
            case .propertyList(let propertyList):
                item.setPropertyList(propertyList, forType: entry.type)
            case .data(let data):
                item.setData(data, forType: entry.type)
            }
        }
        return item
    }
}

private struct PreservedPasteboardSnapshot {
    let items: [PreservedPasteboardItem]

    init(pasteboard: NSPasteboard) {
        self.items = (pasteboard.pasteboardItems ?? []).map(PreservedPasteboardItem.init)
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        _ = pasteboard.writeObjects(items.map { $0.makePasteboardItem() })
    }
}

private struct PendingClipboardRestore {
    let snapshot: PreservedPasteboardSnapshot
    let expectedChangeCount: Int
    let writtenTranscript: String
}

struct AudioImportTranscriptionConfiguration {
    let mode: NoteBrowserTranscriptionMode
    let useLocalTranscription: Bool
    let localTranscriptionModel: TranscriptionModel
    let useLegacyMlxWhisper: Bool
    let transcriptionModel: String
}

private struct AudioImportTaskConfiguration {
    let mode: NoteBrowserTranscriptionMode
    let useLocalTranscription: Bool
    let localTranscriptionModel: TranscriptionModel
    let transcriptionAPIKey: String
    let transcriptionAPIBaseURL: String
    let localWhisperPath: String
    let useLegacyMlxWhisper: Bool
    let transcriptionLanguage: TranscriptionLanguage
    let transcriptionModel: String
    let customVocabulary: String
    let customSystemPrompt: String
    let outputLanguage: String
    let postProcessingEnabled: Bool
    let pressEnterCommandEnabled: Bool
    let nativeWhisperExecution: NativeWhisperExecutionSnapshot?
    let localAIExecution: LocalAITranscriptionExecutionSnapshot?
    let cloudDependencies: CloudTranscriptionDependencies
    let postProcessingService: PostProcessingService

    init(
        transcriptionConfiguration: AudioImportTranscriptionConfiguration,
        transcriptionAPIKey: String,
        transcriptionAPIBaseURL: String,
        localWhisperPath: String,
        transcriptionLanguage: TranscriptionLanguage,
        customVocabulary: String,
        customSystemPrompt: String,
        outputLanguage: String,
        postProcessingEnabled: Bool,
        pressEnterCommandEnabled: Bool,
        nativeWhisperExecution: NativeWhisperExecutionSnapshot?,
        localAIExecution: LocalAITranscriptionExecutionSnapshot?,
        cloudDependencies: CloudTranscriptionDependencies,
        postProcessingService: PostProcessingService
    ) {
        self.mode = transcriptionConfiguration.mode
        self.useLocalTranscription = transcriptionConfiguration.useLocalTranscription
        self.localTranscriptionModel = transcriptionConfiguration.localTranscriptionModel
        self.transcriptionAPIKey = transcriptionAPIKey
        self.transcriptionAPIBaseURL = transcriptionAPIBaseURL
        self.localWhisperPath = localWhisperPath
        self.useLegacyMlxWhisper = transcriptionConfiguration.useLegacyMlxWhisper
        self.transcriptionLanguage = transcriptionLanguage
        self.transcriptionModel = transcriptionConfiguration.transcriptionModel
        self.customVocabulary = customVocabulary
        self.customSystemPrompt = customSystemPrompt
        self.outputLanguage = outputLanguage
        self.postProcessingEnabled = postProcessingEnabled
        self.pressEnterCommandEnabled = pressEnterCommandEnabled
        self.nativeWhisperExecution = nativeWhisperExecution
        self.localAIExecution = localAIExecution
        self.cloudDependencies = cloudDependencies
        self.postProcessingService = postProcessingService
    }

    /// Cloud and Local AI transcription keep chunk checkpoints in the job store.
    var usesJobStore: Bool {
        AppState.usesTranscriptionJobStore(
            useLocalTranscription: useLocalTranscription,
            localAIExecution: localAIExecution
        )
    }

    var historyLocalTranscriptionModelID: String {
        localAIExecution?.modelID ?? localTranscriptionModel.id
    }

    /// Native Whisper runs this transcription and reports its percent (#799).
    var usesNativeWhisper: Bool {
        AppState.usesNativeWhisper(
            useLocalTranscription: useLocalTranscription,
            localAIExecution: localAIExecution,
            nativeWhisperExecution: nativeWhisperExecution
        )
    }

    var systemPrompt: String {
        AppState.resolvedSystemPrompt(customSystemPrompt)
    }

    func makePostProcessingService() -> PostProcessingService {
        postProcessingService
    }

    func makeTranscriptionService(
        cloudExecutionContext: CloudTranscriptionExecutionContext? = nil
    ) throws -> TranscriptionService {
        try TranscriptionService(
            apiKey: transcriptionAPIKey,
            baseURL: transcriptionAPIBaseURL,
            useLocalTranscription: useLocalTranscription,
            localWhisperPath: localWhisperPath.isEmpty ? nil : localWhisperPath,
            useLegacyMlxWhisper: useLegacyMlxWhisper,
            transcriptionLanguage: transcriptionLanguage,
            localTranscriptionModel: localTranscriptionModel,
            transcriptionModel: transcriptionModel,
            nativeWhisperExecution: nativeWhisperExecution,
            localAIExecution: localAIExecution,
            cloudDependencies: cloudDependencies,
            cloudExecutionContext: cloudExecutionContext
        )
    }
}

private struct TranscriptCommandParsingResult {
    let transcript: String
    let shouldPressEnterAfterPaste: Bool
}

struct StoppedTranscriptionCompletionSummary {
    let rawTranscript: String
    let finalTranscript: String
    let prompt: String
    let processingStatus: String
    let shouldPressEnterAfterPaste: Bool
    let spokenLanguage: SpokenLanguageResolution?
    let aiProcessingOutcome: AIProcessingOutcome
    /// The person stopped the cleanup step (#699).
    let postProcessingStopped: Bool

    init(
        rawTranscript: String,
        finalTranscript: String,
        prompt: String,
        processingStatus: String,
        shouldPressEnterAfterPaste: Bool,
        spokenLanguage: SpokenLanguageResolution? = nil,
        aiProcessingOutcome: AIProcessingOutcome = .succeeded,
        postProcessingStopped: Bool = false
    ) {
        self.rawTranscript = rawTranscript
        self.finalTranscript = finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        self.prompt = prompt
        self.processingStatus = processingStatus
        self.shouldPressEnterAfterPaste = shouldPressEnterAfterPaste
        self.spokenLanguage = spokenLanguage
        self.aiProcessingOutcome = aiProcessingOutcome
        self.postProcessingStopped = postProcessingStopped
    }
}

struct StoppedTranscriptionSettingsSnapshot {
    let customVocabulary: String
    let customSystemPrompt: String
    let useLocalTranscription: Bool
    /// True for Cloud and Local AI, which keep chunk checkpoints in the job store.
    var usesJobStore: Bool
    /// The model recorded on the note: the Local AI model when one was used.
    var historyLocalTranscriptionModelID: String
    let localTranscriptionModel: TranscriptionModel
    let transcriptionLanguage: TranscriptionLanguage
    let usedContextCapture: Bool
    let usedPostProcessing: Bool
}

private enum CommandInvocation: String {
    case automatic
    case manual
}

private enum SessionIntent {
    case dictation
    case command(invocation: CommandInvocation, selectedText: String)

    var isCommandMode: Bool {
        switch self {
        case .dictation:
            return false
        case .command:
            return true
        }
    }

    var persistedIntent: PipelineHistoryItemIntent {
        switch self {
        case .dictation:
            return .dictation
        case .command(let invocation, _):
            switch invocation {
            case .automatic:
                return .commandAutomatic
            case .manual:
                return .commandManual
            }
        }
    }

    var persistedSelectedText: String? {
        switch self {
        case .dictation:
            return nil
        case .command(_, let selectedText):
            return selectedText
        }
    }

    var isManualCommand: Bool {
        switch self {
        case .command(invocation: .manual, _):
            return true
        default:
            return false
        }
    }

    static func fromPersisted(intent: PipelineHistoryItemIntent, selectedText: String?) -> SessionIntent {
        if intent == .commandAutomatic, let selectedText {
            return .command(invocation: .automatic, selectedText: selectedText)
        }
        if intent == .commandManual, let selectedText {
            return .command(invocation: .manual, selectedText: selectedText)
        }
        return .dictation
    }
}

enum MeetingSummaryAvailability: Equatable {
    case available
    case featureDisabled
    case modelUnavailable
    case transcriptUnavailable
    case transcriptionInProgress
    case generationInProgress
}

struct RecordingStartLifecycle {
    private(set) var activeID: UUID?
    private var cleanupID: UUID?

    var isIdle: Bool { activeID == nil }

    mutating func begin(_ id: UUID) -> Bool {
        guard activeID == nil else { return false }
        activeID = id
        cleanupID = nil
        return true
    }

    mutating func beginCleanup(for id: UUID) -> Bool {
        guard activeID == id, cleanupID == nil else { return false }
        cleanupID = id
        return true
    }

    mutating func beginOrAdoptCleanup(fallbackID: UUID) -> UUID {
        let id = activeID ?? fallbackID
        activeID = id
        cleanupID = id
        return id
    }

    mutating func finish(_ id: UUID) -> Bool {
        guard activeID == id else { return false }
        activeID = nil
        cleanupID = nil
        return true
    }
}

final class AppState: ObservableObject, @unchecked Sendable {
    static var audioImportCloudTranscriptionDependenciesFactory:
        () -> CloudTranscriptionDependencies = {
            .live
        }
    /// A test's stand-in for every cleanup request; nil in the app, where a
    /// local model's reply is read as it is written.
    static var postProcessingTransport: PostProcessingService.Transport?

    /// Nil when no token is saved; throws when the Keychain can't be read
    /// right now, which isn't a reason to reconnect (#1021).
    static var googleCalendarTokenLoader: (_ accountKey: String, _ allowsAuthenticationUI: Bool) throws -> GoogleCalendarOAuthToken? = { accountKey, allowsAuthenticationUI in
        try GoogleCalendarTokenStore.read(accountKey: accountKey, allowsAuthenticationUI: allowsAuthenticationUI)
    }
    /// Saves a sign-in's token and the account list (#929).
    static var googleCalendarTokenKeychain = GoogleCalendarTokenKeychain.live
    /// Trades a refresh token for a new access token, or nil when sign-in
    /// isn't configured; replaced in tests.
    static var googleCalendarTokenRefresher: (_ token: GoogleCalendarOAuthToken, _ configuration: GoogleCalendarOAuthConfiguration) async throws -> GoogleCalendarOAuthToken? = { token, configuration in
        guard configuration.isConfigured else { return nil }
        return try await GoogleCalendarAuthService.refreshToken(
            clientID: configuration.clientID,
            clientSecret: configuration.clientSecret,
            token: token
        )
    }
    /// Saves a refreshed token under its account; replaced in tests.
    static var googleCalendarRefreshedTokenSaver: (_ token: GoogleCalendarOAuthToken, _ accountKey: String, _ allowsAuthenticationUI: Bool) throws -> Void = { token, accountKey, allowsAuthenticationUI in
        try GoogleCalendarTokenStore.save(token, accountKey: accountKey, allowsAuthenticationUI: allowsAuthenticationUI)
    }
    static var googleCalendarServiceFactory: () -> GoogleCalendarService = {
        GoogleCalendarService()
    }
    /// Waits before each check of what was left waiting for the network.
    /// The path can read online before DNS and routes work.
    static var googleCalendarNetworkRecheckDelays: [UInt64] = [2_000_000_000, 30_000_000_000]
    /// Whether a dropped connection while the network path still looks up
    /// gets a recheck. Off where the network monitor doesn't run (tests).
    static var googleCalendarOfflineRecheckIsEnabled: () -> Bool = {
        NetworkMonitor.shared.isMonitoring && NetworkMonitor.shared.isOnline
    }
    static var modelDownloadQuitAlertPresenter: @MainActor () -> NSApplication.ModalResponse = {
        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Quit while models are downloading?")
        alert.informativeText = localizedCatalogString(
            "Quill will cancel unfinished model downloads and delete partial files before quitting."
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedCatalogString("Quit and Cancel Downloads"))
        alert.addButton(withTitle: localizedCatalogString("Cancel"))
        alert.icon = NSImage(
            systemSymbolName: "exclamationmark.triangle.fill",
            accessibilityDescription: nil
        )
        return alert.runModal()
    }
    static var applicationTerminationReply: @MainActor (Bool) -> Void = {
        NSApp.reply(toApplicationShouldTerminate: $0)
    }
    private struct TranscriptionJob {
        let id: UUID
        let startedAt: Date
        let sessionIntent: SessionIntent
        let sessionContext: AppContext?
        let contextTask: Task<AppContext?, Never>?
        var task: Task<Void, Never>?
        var audioFileName: String?
        var liveNoteID: UUID?
        var recordingStartedAt: Date?
        var recordingEndedAt: Date?
        var isImportedAudio: Bool
        /// The event a meeting reminder started this recording for.
        var calendarSnapshot: RecordingCalendarSnapshot?
        /// Whether this job cleans up its transcript, when it decided so
        /// itself (a dictation shortcut's choice, an import's snapshot);
        /// `nil` follows the Settings switch.
        var usesPostProcessing: Bool? = nil
    }

    private enum ActiveAudioInterruption {
        case muted(previouslyMuted: Bool)
    }

    private struct RecordingAudioSelection: Equatable {
        let inputID: String
        let microphoneDeviceID: String
    }

    private struct PendingRecordingPermissionContext {
        let startRequestID: UUID
        let triggerMode: RecordingTriggerMode
        let selectionSnapshot: AppSelectionSnapshot?
        let manualCommandRequested: Bool?
        let onStarted: (@MainActor () -> Void)?
    }

    private static let retiredNoteBrowserEnabledStorageKey = "note_browser_enabled"
    private let apiKeyStorageKey = CredentialStore.providerAPIKeyAccount
    private let apiBaseURLStorageKey = "api_base_url"
    private let transcriptionEnabledStorageKey = "transcription_enabled"
    private let transcriptionModelStorageKey = AppState.transcriptionModelStorageKeyName
    private let transcriptionAPIURLStorageKey = "transcription_api_url"
    private let transcriptionAPIKeyStorageKey = CredentialStore.transcriptionAPIKeyAccount
    private let postProcessingModelStorageKey = "post_processing_model"
    private let postProcessingFallbackModelStorageKey = "post_processing_fallback_model"
    private let droppedGroqModelsMigratedStorageKey = "groq_dropped_models_migrated"
    private let contextModelStorageKey = "context_model"
    private let meetingSummaryModelStorageKey = "meeting_summary_model"
    private let meetingSummaryFallbackModelStorageKey = "meeting_summary_fallback_model"
    private let postProcessingFallbackChoiceStorageKey = "post_processing_fallback_choice"
    private let postProcessingFallbackChoiceUserSelectedStorageKey =
        "post_processing_fallback_choice_user_selected"
    private let meetingSummaryFallbackChoiceStorageKey = "meeting_summary_fallback_choice"
    private let meetingSummaryFallbackChoiceUserSelectedStorageKey =
        "meeting_summary_fallback_choice_user_selected"
    private let postProcessingFallbackCloudConsentStorageKey =
        "post_processing_fallback_cloud_consent_scope"
    private let meetingSummaryFallbackCloudConsentStorageKey =
        "meeting_summary_fallback_cloud_consent_scope"
    private let meetingSummaryBackendChoiceStorageKey = "meeting_summary_backend_choice"
    private let meetingSummaryOutputLanguageStorageKey = "meeting_summary_output_language"
    private let meetingSummarySettingsInitializedStorageKey = "meeting_summary_settings_initialized"
    private let postProcessingBackendChoiceStorageKey = "post_processing_backend_choice"
    private let contextBackendChoiceStorageKey = "context_backend_choice"
    private let holdShortcutStorageKey = "hold_shortcut"
    private let toggleShortcutStorageKey = "toggle_shortcut"
    private let recordingCancelShortcutStorageKey = "recording_cancel_shortcut"
    private let copyAgainShortcutStorageKey = "copy_again_shortcut"
    private let savedHoldCustomShortcutStorageKey = "saved_hold_custom_shortcut"
    private let savedToggleCustomShortcutStorageKey = "saved_toggle_custom_shortcut"
    private let savedRecordingCancelCustomShortcutStorageKey = "saved_recording_cancel_custom_shortcut"
    private let savedCopyAgainCustomShortcutStorageKey = "saved_copy_again_custom_shortcut"
    private let customVocabularyStorageKey = "custom_vocabulary"
    private let selectedMicrophoneStorageKey = "selected_microphone_id"
    private let selectedMicrophoneDeviceStorageKey = "selected_microphone_device_id"
    private let customSystemPromptStorageKey = "custom_system_prompt"
    private let customContextPromptStorageKey = "custom_context_prompt"
    private let instructionExecutionGuardEnabledStorageKey = "instruction_execution_guard_enabled"
    private let customSystemPromptLastModifiedStorageKey = "custom_system_prompt_last_modified"
    private let customContextPromptLastModifiedStorageKey = "custom_context_prompt_last_modified"
    private let contextScreenshotMaxDimensionStorageKey = "context_screenshot_max_dimension"
    private let shortcutStartDelayStorageKey = "shortcut_start_delay"
    private let doubleTapToToggleStorageKey = "double_tap_to_toggle_enabled"
    private let preserveClipboardStorageKey = "preserve_clipboard"
    private let keepDictationInClipboardHistoryStorageKey = "keep_dictation_in_clipboard_history"
    private let pressEnterVoiceCommandStorageKey = "press_enter_voice_command_enabled"
    private let alertSoundsEnabledStorageKey = "alert_sounds_enabled"
    private let soundVolumeStorageKey = "sound_volume"
    private let voiceMacrosStorageKey = "voice_macros"
    private let useLocalTranscriptionStorageKey = "use_local_transcription"
    private let localWhisperPathStorageKey = "local_whisper_path"
    private let useLegacyMlxWhisperStorageKey = "use_legacy_mlx_whisper"
    private let showLegacyMlxWhisperOptionsStorageKey = "show_legacy_mlx_whisper_options"
    private let disableContextCaptureStorageKey = "disable_context_capture"
    private let disableAutoPasteStorageKey = "disable_auto_paste"
    private let disablePostProcessingStorageKey = "disable_post_processing"
    private let disableMeetingSummaryStorageKey = "disable_meeting_summary"
    private static let disableSpeakerLabelsStorageKey = "disable_speaker_labels"
    private let transcriptionLanguageStorageKey = "transcription_language"
    private let outputLanguageStorageKey = "output_language"
    private let localTranscriptionModelStorageKey = AppState.localTranscriptionModelStorageKeyName
    private let localAITranscriptionModelStorageKey = "local_ai_transcription_model"
    private let commandModeEnabledStorageKey = "command_mode_enabled"
    private let commandModeStyleStorageKey = "command_mode_style"
    private let commandModeManualModifierStorageKey = "command_mode_manual_modifier"
    private let realtimeStreamingEnabledStorageKey = "realtime_streaming_enabled"
    private let realtimeStreamingModelStorageKey = "realtime_streaming_model"
    private let showRealtimeTranscriptionOptionStorageKey = "show_realtime_transcription_option"
    private let dictationAudioInterruptionEnabledStorageKey = "dictation_audio_interruption_enabled"
    private let recordingOverlayLayoutStorageKey = "recording_overlay_layout"
    private let overlayWaveformDisplayModeStorageKey = "overlay_waveform_display_mode"
    static let appleCalendarAccountID = "apple-calendar"
    private static let appleCalendarEnabledStorageKey = "apple_calendar_enabled"
    private static let appleCalendarSelectedIDsStorageKey = "apple_calendar_selected_ids"
    private let calendarRecordingRemindersEnabledStorageKey = "calendar_recording_reminders_enabled"
    private let legacyCalendarRecordingReminderLeadMinutesStorageKey = "calendar_recording_reminder_lead_minutes"
    private let calendarRecordingReminderLeadMinutesListStorageKey = "calendar_recording_reminder_lead_minutes_list"
    private let calendarRecordingReminderRefreshIntervalMinutesStorageKey = "calendar_recording_reminder_refresh_interval_minutes"
    private let pendingMutedAudioRestoreStorageKey = "pending_muted_audio_restore"
    private let pasteAfterShortcutReleaseDelay: TimeInterval = 0.03
    private let pressEnterAfterPasteDelay: TimeInterval = 0.08
    private let clipboardRestoreDelay: TimeInterval = 1.0
    let maxPipelineHistoryCount = Int.max
    static let defaultContextScreenshotMaxDimension = Int(AppContextService.defaultScreenshotMaxDimension)
    static let contextScreenshotDimensionOptions = [1024, 768, 640, 512]
    static let defaultTranscriptionModel = "whisper-large-v3"
    static let defaultPostProcessingModel = ModelConfiguration.defaultLLMModelID
    static let defaultPostProcessingFallbackModel = ModelConfiguration.groqQwenModelID
    static let defaultContextModel = ModelConfiguration.groqQwenModelID
    static let defaultMeetingSummaryModel = defaultPostProcessingModel
    static let defaultMeetingSummaryFallbackModel = defaultPostProcessingFallbackModel
    private static let deprecatedDefaultContextModel = "meta-llama/llama-4-scout-17b-16e-instruct"
    private static let trailingPressEnterCommandPattern = try! NSRegularExpression(
        pattern: #"(?i)(?:^|[ \t\r\n,;:\-]+)press[ \t\r\n]+enter[\s\p{P}]*$"#
    )

    private static let transcriptionModelStorageKeyName = "transcription_model"
    private static let localTranscriptionModelStorageKeyName = "local_transcription_model"
    private static let legacyAPITranscriptionModelStorageKeyName = "api_transcription_model"

    private static func migrateModelStorageKeys() {
        let defaults = UserDefaults.standard
        let sharedValue = defaults.string(forKey: transcriptionModelStorageKeyName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let legacyAPIValue = defaults.string(forKey: legacyAPITranscriptionModelStorageKeyName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let localValue = defaults.string(forKey: localTranscriptionModelStorageKeyName)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sharedLooksLikeLocalModel = !sharedValue.isEmpty && TranscriptionModel.all.contains(where: { $0.id == sharedValue })

        if localValue.isEmpty, sharedLooksLikeLocalModel {
            defaults.set(sharedValue, forKey: localTranscriptionModelStorageKeyName)
        }

        if !legacyAPIValue.isEmpty {
            defaults.set(legacyAPIValue, forKey: transcriptionModelStorageKeyName)
            defaults.removeObject(forKey: legacyAPITranscriptionModelStorageKeyName)
        } else if sharedLooksLikeLocalModel {
            defaults.set(defaultTranscriptionModel, forKey: transcriptionModelStorageKeyName)
        }
    }

    private static func normalizedCloudModelID(
        _ modelID: String,
        defaultModelID: String
    ) -> String {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultModelID : trimmed
    }

    private static func normalizedAIProcessingBackendChoice(
        _ choice: AIProcessingBackendChoice,
        fallbackCloudModelID: String,
        defaultCloudModelID: String
    ) -> AIProcessingBackendChoice {
        guard case .cloud(let modelID) = choice else { return choice }
        let fallback = normalizedCloudModelID(
            fallbackCloudModelID,
            defaultModelID: defaultCloudModelID
        )
        let normalizedModelID = normalizedCloudModelID(
            modelID,
            defaultModelID: fallback
        )
        return .cloud(modelID: normalizedModelID)
    }

    private static let firstInstallDefaultsVersion = 1
    private static let firstInstallDefaultsVersionKey = "first_install_defaults_version"

    private static func seedFirstInstallDefaultsIfNeeded(
        defaults: UserDefaults,
        hasCompletedSetup: Bool
    ) {
        guard defaults.integer(forKey: firstInstallDefaultsVersionKey)
                < firstInstallDefaultsVersion else { return }

        if hasCompletedSetup {
            defaults.set(firstInstallDefaultsVersion, forKey: firstInstallDefaultsVersionKey)
            return
        }

        if defaults.object(forKey: "disable_auto_paste") == nil {
            defaults.set(true, forKey: "disable_auto_paste")
        }
        if defaults.object(forKey: "transcription_language") == nil {
            defaults.set("auto", forKey: "transcription_language")
        }
        if defaults.object(forKey: "recording_overlay_layout") == nil {
            defaults.set(RecordingOverlayLayout.notchSides.rawValue, forKey: "recording_overlay_layout")
        }
        if defaults.object(forKey: "overlay_waveform_display_mode") == nil {
            defaults.set(OverlayWaveformDisplayMode.hoverTime.rawValue, forKey: "overlay_waveform_display_mode")
        }
        if defaults.object(forKey: "press_enter_voice_command_enabled") == nil {
            defaults.set(false, forKey: "press_enter_voice_command_enabled")
        }

        defaults.set(firstInstallDefaultsVersion, forKey: firstInstallDefaultsVersionKey)
    }

    @Published var hasCompletedSetup: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedSetup, forKey: "hasCompletedSetup")
        }
    }

    @Published var transcriptionEnabled: Bool {
        didSet {
            if !transcriptionEnabled, oldValue { modelPopoverTurnOnWhenReady[.transcription] = nil }
            UserDefaults.standard.set(
                transcriptionEnabled,
                forKey: transcriptionEnabledStorageKey
            )
            guard transcriptionEnabled, oldValue != transcriptionEnabled else { return }
            scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()
        }
    }

    @Published var apiKey: String {
        didSet {
            persistAPIKey(apiKey)
            rebuildContextService()
        }
    }

    @Published var apiBaseURL: String {
        didSet {
            persistAPIBaseURL(apiBaseURL)
            rebuildContextService()
            // Consent to a cloud fallback covers only the provider it was
            // given for.
            reconcileFallbackState(for: .postProcessing)
            reconcileFallbackState(for: .meetingSummary)
        }
    }

    @Published var transcriptionAPIURL: String {
        didSet {
            persistOptionalAPIValue(transcriptionAPIURL, account: transcriptionAPIURLStorageKey)
        }
    }

    @Published var transcriptionAPIKey: String {
        didSet {
            persistOptionalAPIValue(transcriptionAPIKey, account: transcriptionAPIKeyStorageKey)
        }
    }

    /// The cloud providers the user agreed to send to (#693). Settings and
    /// setup ask before a key is saved for a provider without consent.
    /// Sending doesn't check it: a key saved before #693 has no grant, and
    /// Settings shows it as not agreed. Kept on this Mac only.
    @Published private(set) var cloudConsent = CloudConsentLedger.load(from: .standard)

    var cloudConsentTargets: CloudConsentTargets {
        CloudConsentTargets(
            apiBaseURL: apiBaseURL,
            apiKey: apiKey,
            apiKeyIsUnreadable: unreadableAPIKeyAccounts.contains(apiKeyStorageKey),
            transcriptionAPIURL: transcriptionAPIURL,
            transcriptionAPIKey: transcriptionAPIKey,
            transcriptionAPIKeyIsUnreadable: unreadableAPIKeyAccounts.contains(transcriptionAPIKeyStorageKey)
        )
    }

    func grantCloudConsent(forBaseURL baseURL: String) {
        cloudConsent.grant(forBaseURL: baseURL)
        cloudConsent.save(to: .standard)
    }

    /// What clearing a key in Settings does (#723).
    enum CloudConsentKeyClear: Equatable {
        /// Only that key is deleted: one saved before consent, as before, or
        /// one whose provider the other key still goes to, which keeps
        /// consent and its key.
        case delete
        /// The key goes to an agreed provider: the same withdrawal as
        /// Withdraw, after the same confirmation.
        case withdraw(CloudConsentTargets.Target)
        /// As `withdraw`, but recording or transcribing: the key stays.
        case refusedWhileBusy
    }

    func cloudConsentKeyClear(_ field: CloudConsentTargets.KeyField) -> CloudConsentKeyClear {
        guard let target = cloudConsentTargets.consentedTarget(forClearing: field, in: cloudConsent) else {
            return .delete
        }
        return isTranscriptionConfigurationLocked ? .refusedWhileBusy : .withdraw(target)
    }

    /// Withdrawing clears each saved key that would go to that provider, so
    /// nothing more is sent there until a key is saved (and agreed to) again.
    /// It's refused while recording or transcribing, as a realtime stream
    /// keeps sending until it ends; Settings says so before calling this.
    enum CloudConsentWithdrawResult: Equatable {
        case withdrawn
        case refusedWhileBusy
        /// The Keychain couldn't delete a key; `errorMessage` says so, and
        /// consent and the keys stay.
        case keychainFailed
    }

    @discardableResult
    func withdrawCloudConsent(for target: CloudConsentTargets.Target) -> CloudConsentWithdrawResult {
        guard !isTranscriptionConfigurationLocked else { return .refusedWhileBusy }
        let withdrawal = cloudConsentTargets.withdrawal(forOrigin: target.origin)
        // A cleared key goes from the Keychain too, one it couldn't return at
        // launch included: a later launch could read it and send it here.
        var accounts: [String] = []
        if withdrawal.clearsAPIKey { accounts.append(apiKeyStorageKey) }
        if withdrawal.clearsTranscriptionAPIKey { accounts.append(transcriptionAPIKeyStorageKey) }
        // Delete from the Keychain first. If that fails, consent and the keys
        // stay, so a saved key never goes anywhere without consent.
        do {
            for account in accounts {
                try credentialStore.delete(account: account)
                unreadableAPIKeyAccounts.remove(account)
            }
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(
                prefix: localizedCatalogString("Unable to save API key"),
                providerDetail: error.localizedDescription
            )
            return .keychainFailed
        }
        cloudConsent.revoke(forBaseURL: target.baseURL)
        cloudConsent.save(to: .standard)
        if withdrawal.clearsAPIKey { apiKey = "" }
        if withdrawal.clearsTranscriptionAPIKey { transcriptionAPIKey = "" }
        if withdrawal.clearsTranscriptionAPIURL { transcriptionAPIURL = "" }
        return .withdrawn
    }

    @Published var transcriptionModel: String {
        didSet {
            UserDefaults.standard.set(transcriptionModel, forKey: transcriptionModelStorageKey)
        }
    }

    @Published var postProcessingModel: String {
        didSet {
            UserDefaults.standard.set(postProcessingModel, forKey: postProcessingModelStorageKey)
            if case .cloud = postProcessingBackendChoice {
                let derivedChoice = AIProcessingBackendChoice.cloud(
                    modelID: resolvedPostProcessingCloudModelID
                )
                if derivedChoice != postProcessingBackendChoice {
                    postProcessingBackendChoice = derivedChoice
                }
            }
        }
    }

    /// What post-processing retries with when its model fails (#580).
    @Published private(set) var postProcessingFallbackState: AIProcessingFallbackState {
        didSet { persistFallbackState(for: .postProcessing) }
    }

    var postProcessingFallbackChoice: AIProcessingFallbackChoice {
        postProcessingFallbackState.choice
    }

    /// True once the person picks the post-processing fallback themselves;
    /// until then it follows the primary model's backend.
    var postProcessingFallbackChoiceIsUserSelected: Bool {
        postProcessingFallbackState.isUserSelected
    }

    @Published var contextModel: String {
        didSet {
            UserDefaults.standard.set(contextModel, forKey: contextModelStorageKey)
            if case .cloud = contextBackendChoice {
                let derivedChoice = AIProcessingBackendChoice.cloud(
                    modelID: resolvedContextCloudModelID
                )
                if derivedChoice != contextBackendChoice {
                    contextBackendChoice = derivedChoice
                }
            }
        }
    }

    @Published var meetingSummaryModel: String {
        didSet {
            UserDefaults.standard.set(
                meetingSummaryModel,
                forKey: meetingSummaryModelStorageKey
            )
            if case .cloud = meetingSummaryBackendChoice {
                let derivedChoice = AIProcessingBackendChoice.cloud(
                    modelID: resolvedMeetingSummaryCloudModelID
                )
                if derivedChoice != meetingSummaryBackendChoice {
                    meetingSummaryBackendChoice = derivedChoice
                }
            }
        }
    }

    /// What meeting summary retries with when its model fails (#580).
    @Published private(set) var meetingSummaryFallbackState: AIProcessingFallbackState {
        didSet { persistFallbackState(for: .meetingSummary) }
    }

    var meetingSummaryFallbackChoice: AIProcessingFallbackChoice {
        meetingSummaryFallbackState.choice
    }

    var meetingSummaryFallbackChoiceIsUserSelected: Bool {
        meetingSummaryFallbackState.isUserSelected
    }

    @Published var meetingSummaryOutputLanguage: String {
        didSet {
            UserDefaults.standard.set(
                meetingSummaryOutputLanguage,
                forKey: meetingSummaryOutputLanguageStorageKey
            )
        }
    }

    @Published var holdShortcut: ShortcutBinding {
        didSet {
            persistShortcut(holdShortcut, key: holdShortcutStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published var toggleShortcut: ShortcutBinding {
        didSet {
            persistShortcut(toggleShortcut, key: toggleShortcutStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published var recordingCancelShortcut: ShortcutBinding {
        didSet {
            persistShortcut(recordingCancelShortcut, key: recordingCancelShortcutStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published var copyAgainShortcut: ShortcutBinding {
        didSet {
            persistShortcut(copyAgainShortcut, key: copyAgainShortcutStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published private(set) var savedHoldCustomShortcut: ShortcutBinding? {
        didSet {
            persistOptionalShortcut(savedHoldCustomShortcut, key: savedHoldCustomShortcutStorageKey)
        }
    }

    @Published private(set) var savedToggleCustomShortcut: ShortcutBinding? {
        didSet {
            persistOptionalShortcut(savedToggleCustomShortcut, key: savedToggleCustomShortcutStorageKey)
        }
    }

    @Published private(set) var savedRecordingCancelCustomShortcut: ShortcutBinding? {
        didSet {
            persistOptionalShortcut(savedRecordingCancelCustomShortcut, key: savedRecordingCancelCustomShortcutStorageKey)
        }
    }

    @Published private(set) var savedCopyAgainCustomShortcut: ShortcutBinding? {
        didSet {
            persistOptionalShortcut(savedCopyAgainCustomShortcut, key: savedCopyAgainCustomShortcutStorageKey)
        }
    }

    @Published var isCommandModeEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isCommandModeEnabled, forKey: commandModeEnabledStorageKey)
            updateInsertionAccessibilityPreparation()
            if !isCommandModeEnabled {
                LazyAccessibilityActivation.restore(on: insertionAccessibilityQueue)
            }
            restartHotkeyMonitoring()
        }
    }

    @Published var commandModeStyle: CommandModeStyle {
        didSet {
            UserDefaults.standard.set(commandModeStyle.rawValue, forKey: commandModeStyleStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published private(set) var commandModeManualModifier: CommandModeManualModifier {
        didSet {
            UserDefaults.standard.set(commandModeManualModifier.rawValue, forKey: commandModeManualModifierStorageKey)
            restartHotkeyMonitoring()
        }
    }

    @Published var customVocabulary: String {
        didSet {
            UserDefaults.standard.set(customVocabulary, forKey: customVocabularyStorageKey)
        }
    }

    @Published var customSystemPrompt: String {
        didSet {
            UserDefaults.standard.set(customSystemPrompt, forKey: customSystemPromptStorageKey)
        }
    }

    @Published var customContextPrompt: String {
        didSet {
            UserDefaults.standard.set(customContextPrompt, forKey: customContextPromptStorageKey)
            rebuildContextService()
        }
    }

    @Published var instructionExecutionGuardEnabled: Bool {
        didSet {
            UserDefaults.standard.set(
                instructionExecutionGuardEnabled,
                forKey: instructionExecutionGuardEnabledStorageKey
            )
        }
    }

    @Published var desktopScreenshotFallbackEnabled: Bool {
        didSet {
            DesktopScreenshotFallbackPreference.save(desktopScreenshotFallbackEnabled, to: .standard)
            rebuildContextService()
        }
    }

    @Published var contextScreenshotMaxDimension: Int {
        didSet {
            let normalizedDimension = Self.normalizedContextScreenshotMaxDimension(contextScreenshotMaxDimension)
            if normalizedDimension != contextScreenshotMaxDimension {
                contextScreenshotMaxDimension = normalizedDimension
            }
            UserDefaults.standard.set(contextScreenshotMaxDimension, forKey: contextScreenshotMaxDimensionStorageKey)
            rebuildContextService()
        }
    }

    @Published var customSystemPromptLastModified: String {
        didSet {
            UserDefaults.standard.set(customSystemPromptLastModified, forKey: customSystemPromptLastModifiedStorageKey)
        }
    }

    @Published var customContextPromptLastModified: String {
        didSet {
            UserDefaults.standard.set(customContextPromptLastModified, forKey: customContextPromptLastModifiedStorageKey)
        }
    }

    @Published var shortcutStartDelay: TimeInterval {
        didSet {
            UserDefaults.standard.set(shortcutStartDelay, forKey: shortcutStartDelayStorageKey)
        }
    }

    /// A quick second press of Hold to Talk keeps recording, as Tap to
    /// Toggle does; pressing it again stops (upstream #349).
    @Published var doubleTapToToggleEnabled: Bool {
        didSet {
            UserDefaults.standard.set(doubleTapToToggleEnabled, forKey: doubleTapToToggleStorageKey)
        }
    }

    /// Whether Hold to Talk recordings run post-processing: the Settings
    /// switch, or always on or off (upstream #347).
    @Published var holdShortcutPostProcessingPreference: ShortcutPostProcessingPreference {
        didSet {
            holdShortcutPostProcessingPreference.save(
                to: .standard,
                key: ShortcutPostProcessingPreference.holdStorageKey
            )
        }
    }

    /// Whether Tap to Toggle recordings run post-processing (upstream #347).
    @Published var toggleShortcutPostProcessingPreference: ShortcutPostProcessingPreference {
        didSet {
            toggleShortcutPostProcessingPreference.save(
                to: .standard,
                key: ShortcutPostProcessingPreference.toggleStorageKey
            )
        }
    }

    /// The current recording's post-processing choice, fixed when it
    /// started from a dictation shortcut; `nil` follows the Settings switch.
    private var activeRecordingPostProcessingOverride: Bool?
    /// The dictation shortcut a pending start began with (#347).
    private var pendingShortcutStartOrigin: RecordingTriggerMode?

    /// Whether the current recording runs post-processing.
    private var activeRecordingUsesPostProcessing: Bool {
        activeRecordingPostProcessingOverride ?? !disablePostProcessing
    }

    /// Stream audio to the transcription backend during recording via the
    /// OpenAI Realtime WebSocket. Reduces wall-clock latency between "stop"
    /// and text-ready because most of the transcription work happens while
    /// the user is still speaking.
    @Published var realtimeStreamingEnabled: Bool {
        didSet {
            UserDefaults.standard.set(realtimeStreamingEnabled, forKey: realtimeStreamingEnabledStorageKey)
        }
    }

    /// Whether Realtime should appear as a selectable transcription option in
    /// Settings and the Note Browser. Realtime otherwise stays hidden from
    /// both pickers unless it is already the active choice.
    @Published var showRealtimeTranscriptionOption: Bool {
        didSet {
            UserDefaults.standard.set(
                showRealtimeTranscriptionOption,
                forKey: showRealtimeTranscriptionOptionStorageKey
            )
        }
    }

    /// Model ID the realtime WebSocket should transcribe with. Empty means
    /// "use the server's default".
    @Published var realtimeStreamingModel: String {
        didSet {
            UserDefaults.standard.set(realtimeStreamingModel, forKey: realtimeStreamingModelStorageKey)
        }
    }

    @Published var dictationAudioInterruptionEnabled: Bool {
        didSet {
            UserDefaults.standard.set(
                dictationAudioInterruptionEnabled,
                forKey: dictationAudioInterruptionEnabledStorageKey
            )
        }
    }

    @Published var recordingOverlayLayout: RecordingOverlayLayout {
        didSet {
            UserDefaults.standard.set(recordingOverlayLayout.rawValue, forKey: recordingOverlayLayoutStorageKey)
            overlayManager.setRecordingOverlayLayout(recordingOverlayLayout)
        }
    }

    @Published var overlayWaveformDisplayMode: OverlayWaveformDisplayMode {
        didSet {
            UserDefaults.standard.set(overlayWaveformDisplayMode.rawValue, forKey: overlayWaveformDisplayModeStorageKey)
            overlayManager.setWaveformDisplayMode(overlayWaveformDisplayMode)
        }
    }

    /// Connected Google accounts, in the order they were connected (#929).
    @Published private(set) var googleCalendarAccounts: [GoogleCalendarAccountState] = []
    @Published private(set) var availableGoogleCalendarsByAccount: [String: [GoogleCalendarInfo]] = [:]
    /// Accounts whose calendar list is being read.
    @Published private(set) var busyGoogleAccountKeys: Set<String> = []
    /// A Google sign-in waiting for the browser.
    @Published private(set) var pendingGoogleSignIn: PendingGoogleSignIn?
    /// A failed sign-in's error, or the note that an account was already
    /// connected.
    @Published private(set) var googleSignInMessage: GoogleSignInMessage?
    /// Counts finished Google sign-ins, so views that read calendars can
    /// read again after a Reconnect that changed nothing else.
    @Published private(set) var googleSignInCount = 0
    /// The Google account whose calendar selection sheet Settings shows.
    @Published var calendarSelectionSheetGoogleAccountKey: String?
    @Published private(set) var appleCalendarEnabled = UserDefaults.standard.bool(forKey: AppState.appleCalendarEnabledStorageKey)
    @Published private(set) var appleCalendarAuthorization = AppleCalendarService.authorization()
    @Published private(set) var availableAppleCalendars: [AppleCalendarInfo] = []
    /// When Quill last read the Mac Calendar app successfully.
    @Published private(set) var appleCalendarLastCheckedAt: Date?
    /// True while Ask Again resets access and waits for the prompt.
    @Published private(set) var isAskingForAppleCalendarAccess = false
    @Published private(set) var appleCalendarSelectedIDs = AppState.loadStringSet(forKey: AppState.appleCalendarSelectedIDsStorageKey)
    /// The source whose calendar selection sheet Settings should show.
    @Published var calendarSelectionSheetProvider: CalendarProvider?
    @MainActor private lazy var appleCalendarService = AppleCalendarService()
    private var appleCalendarChangeObserver: NSObjectProtocol?
    private var networkReturnObserver: NSObjectProtocol?
    private var networkReturnCheck: Task<Void, Never>?
    private var networkReturnCheckID: UUID?
    /// Accounts whose last reminder refresh couldn't reach Google for lack
    /// of network, so it runs again when the network is back, whatever the
    /// status shows.
    private var googleRemindersAwaitNetworkKeys: Set<String> = []
    /// A Google request failed as offline while the Mac's network path still
    /// looked up, so no network-return notice will come. One recheck is
    /// scheduled for it until Google answers or the network returns.
    private var hasScheduledOfflineRecheck = false
    /// Bumped when an account is connected, signed in again, re-keyed, or
    /// disconnected, so a fetch that started before doesn't save its events.
    private var googleAccountGenerations: [String: Int] = [:]
    private var appleCalendarChangeDebounce: DispatchWorkItem?
    private var appleCalendarLastRequestDeclined = false

    var appleCalendarRowState: AppleCalendarRowState {
        AppleCalendarRowState.resolve(
            isEnabled: appleCalendarEnabled,
            authorization: appleCalendarAuthorization,
            selectedCount: appleCalendarSelectedIDs.count
        )
    }

    /// Calendar IDs to read from the Mac Calendar app, or empty when Apple
    /// Calendar is not usable right now.
    var readableAppleCalendarIDs: Set<String> {
        appleCalendarRowState == .connected(needsSelection: false) ? appleCalendarSelectedIDs : []
    }

    var hasSelectedCalendarSource: Bool {
        CalendarReminderAvailability.isAvailable(
            googleSelected: googleCalendarAccounts.reduce(0) { $0 + $1.selectedCalendarIDs.count },
            appleRowState: appleCalendarRowState,
            appleSelected: appleCalendarSelectedIDs.count
        )
    }

    @Published var calendarRecordingRemindersEnabled: Bool {
        didSet {
            UserDefaults.standard.set(calendarRecordingRemindersEnabled, forKey: calendarRecordingRemindersEnabledStorageKey)
            scheduleCalendarRecordingReminderRefreshFromPropertyChange()
        }
    }

    @Published var calendarRecordingReminderLeadMinutes: [Int] {
        didSet {
            let normalized = CalendarRecordingReminderScheduler.normalizedLeadMinutes(calendarRecordingReminderLeadMinutes)
            if normalized != calendarRecordingReminderLeadMinutes {
                calendarRecordingReminderLeadMinutes = normalized
                return
            }
            UserDefaults.standard.set(calendarRecordingReminderLeadMinutes, forKey: calendarRecordingReminderLeadMinutesListStorageKey)
            scheduleCalendarRecordingReminderRefreshFromPropertyChange()
        }
    }

    @Published var calendarRecordingReminderRefreshIntervalMinutes: Int {
        didSet {
            let normalized = CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(calendarRecordingReminderRefreshIntervalMinutes)
            if normalized != calendarRecordingReminderRefreshIntervalMinutes {
                calendarRecordingReminderRefreshIntervalMinutes = normalized
                return
            }
            UserDefaults.standard.set(calendarRecordingReminderRefreshIntervalMinutes, forKey: calendarRecordingReminderRefreshIntervalMinutesStorageKey)
            scheduleCalendarRecordingReminderRefreshFromPropertyChange()
        }
    }

    private var builtInGoogleCalendarClientID: String {
        Bundle.main.object(forInfoDictionaryKey: "GoogleCalendarOAuthClientID") as? String ?? ""
    }

    private var builtInGoogleCalendarClientSecret: String {
        Bundle.main.object(forInfoDictionaryKey: "GoogleCalendarOAuthClientSecret") as? String ?? ""
    }

    /// Puts a dictation into the field where it started, even after
    /// switching apps (upstream #340). Off by default.
    @Published var originalFieldInsertionEnabled: Bool {
        didSet {
            UserDefaults.standard.set(originalFieldInsertionEnabled, forKey: OriginalFieldInsertionPreference.storageKey)
            updateInsertionAccessibilityPreparation()
        }
    }

    @Published var preserveClipboard: Bool {
        didSet {
            UserDefaults.standard.set(preserveClipboard, forKey: preserveClipboardStorageKey)
        }
    }

    @Published var keepDictationInClipboardHistory: Bool {
        didSet {
            UserDefaults.standard.set(keepDictationInClipboardHistory, forKey: keepDictationInClipboardHistoryStorageKey)
        }
    }

    @Published var isPressEnterVoiceCommandEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isPressEnterVoiceCommandEnabled, forKey: pressEnterVoiceCommandStorageKey)
        }
    }

    @Published var alertSoundsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(alertSoundsEnabled, forKey: alertSoundsEnabledStorageKey)
        }
    }

    @Published var useLocalTranscription: Bool {
        didSet {
            UserDefaults.standard.set(useLocalTranscription, forKey: useLocalTranscriptionStorageKey)
        }
    }

    @Published var localWhisperPath: String {
        didSet {
            UserDefaults.standard.set(localWhisperPath, forKey: localWhisperPathStorageKey)
        }
    }

    @Published var useLegacyMlxWhisper: Bool {
        didSet {
            UserDefaults.standard.set(useLegacyMlxWhisper, forKey: useLegacyMlxWhisperStorageKey)
            guard oldValue != useLegacyMlxWhisper else { return }
            scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()
        }
    }

    @Published var showLegacyMlxWhisperOptions: Bool {
        didSet {
            UserDefaults.standard.set(showLegacyMlxWhisperOptions, forKey: showLegacyMlxWhisperOptionsStorageKey)
        }
    }

    @Published var disableContextCapture: Bool {
        didSet {
            UserDefaults.standard.set(disableContextCapture, forKey: disableContextCaptureStorageKey)
            if disableContextCapture, !oldValue {
                // Turned off during a recording: what was captured, or is
                // still being captured, isn't sent to cleanup (upstream #341).
                contextCaptureGeneration = UUID()
                contextCaptureTask?.cancel()
                contextCaptureTask = nil
                capturedContext = nil
            }
        }
    }

    @Published var disableAutoPaste: Bool {
        didSet {
            UserDefaults.standard.set(disableAutoPaste, forKey: disableAutoPasteStorageKey)
            updateInsertionAccessibilityPreparation()
        }
    }

    @Published var disablePostProcessing: Bool {
        didSet {
            UserDefaults.standard.set(disablePostProcessing, forKey: disablePostProcessingStorageKey)
            if disablePostProcessing, !oldValue { modelPopoverTurnOnWhenReady[.postProcessing] = nil }
            noteWorkSettingChanged()
        }
    }

    /// No speakers are found while off (#190). Ones already found stay.
    @Published var disableSpeakerLabels = UserDefaults.standard.bool(forKey: AppState.disableSpeakerLabelsStorageKey) {
        didSet {
            UserDefaults.standard.set(disableSpeakerLabels, forKey: Self.disableSpeakerLabelsStorageKey)
        }
    }

    @Published var disableMeetingSummary: Bool {
        didSet {
            UserDefaults.standard.set(
                disableMeetingSummary,
                forKey: disableMeetingSummaryStorageKey
            )
            if disableMeetingSummary, !oldValue { modelPopoverTurnOnWhenReady[.meetingSummary] = nil }
        }
    }

    @Published var transcriptionLanguage: TranscriptionLanguage {
        didSet {
            UserDefaults.standard.set(transcriptionLanguage.code, forKey: transcriptionLanguageStorageKey)
        }
    }

    @Published var outputLanguage: String {
        didSet {
            UserDefaults.standard.set(outputLanguage, forKey: outputLanguageStorageKey)
        }
    }

    @Published var localTranscriptionModel: TranscriptionModel {
        didSet {
            UserDefaults.standard.set(localTranscriptionModel.id, forKey: localTranscriptionModelStorageKey)
        }
    }

    /// The Local AI model used for transcription, or nil when transcription
    /// uses another backend. Kept even if the model later becomes unavailable,
    /// so the choice shows as unavailable instead of silently switching.
    @Published var localAITranscriptionModelID: String? {
        didSet {
            if let localAITranscriptionModelID {
                UserDefaults.standard.set(
                    localAITranscriptionModelID,
                    forKey: localAITranscriptionModelStorageKey
                )
            } else {
                UserDefaults.standard.removeObject(
                    forKey: localAITranscriptionModelStorageKey
                )
            }
        }
    }

    @Published private(set) var nativeWhisperInstallStatus: NativeWhisperInstallStatus
    @Published private(set) var nativeWhisperInstallProgress: NativeWhisperDownloadProgress
    @Published private(set) var isInstallingNativeWhisper = false
    @Published private(set) var nativeWhisperInstallError: String?
    @Published private(set) var nativeWhisperInstallIssue: QuillUserIssueRecord?
    @Published private(set) var pendingNativeWhisperAutoSelectionModelID: String?

    var willAutoSelectNativeWhisperWhenReady: Bool {
        pendingNativeWhisperAutoSelectionModelID != nil
    }

    @MainActor
    /// The Note Browser button shows only the model, so people can tell which
    /// model transcribes; the menu sections show Cloud or On This Mac.
    var noteBrowserTranscriptionChoiceLabel: String {
        noteBrowserTranscriptionDisplay(for: currentNoteBrowserTranscriptionChoice)
            .localizedModelName()
    }

    @MainActor
    var noteBrowserTranscriptionChoiceDetailLabel: String {
        noteBrowserTranscriptionDisplay(for: currentNoteBrowserTranscriptionChoice).localizedCurrentLabel()
    }

    @MainActor
    var currentNoteBrowserTranscriptionChoice: TranscriptionBackendChoice {
        if useLocalTranscription {
            if let localAITranscriptionModelID {
                return .localAI(modelID: localAITranscriptionModelID)
            }
            if localTranscriptionModel.isAppleSpeech {
                return .appleLive
            }
            if useLegacyMlxWhisper {
                return .legacyMlxWhisper(model: localTranscriptionModel)
            }
            return nativeWhisperChoice
        }
        return realtimeStreamingEnabled ? apiRealtimeChoice : apiStandardChoice
    }

    @MainActor
    var currentNoteBrowserTranscriptionMode: NoteBrowserTranscriptionMode {
        currentNoteBrowserTranscriptionChoice.mode
    }

    /// The Cloud Standard models Settings, the Note Browser, and the choice
    /// sheets list: Groq's models on Groq's address, and the model the app
    /// sends (the saved one, or the default when none is saved) (#910).
    var standardAPIModelIDs: [String] {
        ModelConfiguration.transcriptionModelIDs(
            baseURL: resolvedTranscriptionBaseURL,
            savedModelID: resolvedStandardTranscriptionModelID
        )
    }

    @MainActor
    var noteBrowserTranscriptionChoiceDisplays: [TranscriptionChoiceDisplay] {
        let standardDisplays = standardAPIModelIDs.map { modelID in
            noteBrowserTranscriptionDisplay(for: .apiStandard(modelID: modelID))
        }
        let realtimeDisplays = (showRealtimeTranscriptionOption || realtimeStreamingEnabled)
            ? [noteBrowserTranscriptionDisplay(for: apiRealtimeChoice)]
            : []
        return standardDisplays + realtimeDisplays + [
            noteBrowserTranscriptionDisplay(for: nativeWhisperChoice)
        ] + localAITranscriptionChoices.map {
            noteBrowserTranscriptionDisplay(for: $0)
        } + [
            noteBrowserTranscriptionDisplay(for: .appleLive)
        ] + installedLegacyLocalWhisperModels.map { model in
            noteBrowserTranscriptionDisplay(for: .legacyMlxWhisper(model: model))
        }
    }

    @MainActor
    func label(for mode: NoteBrowserTranscriptionMode) -> String {
        noteBrowserTranscriptionDisplay(for: preferredNoteBrowserTranscriptionChoice(for: mode)).localizedCurrentLabel()
    }

    @MainActor
    func noteBrowserTranscriptionDisplay(for choice: TranscriptionBackendChoice) -> TranscriptionChoiceDisplay {
        switch choice {
        case .apiStandard(let modelID):
            let resolvedModelID = nonEmptyModelID(modelID) ?? resolvedStandardTranscriptionModelID
            return TranscriptionChoiceDisplay(
                choice: .apiStandard(modelID: resolvedModelID),
                section: "Cloud",
                title: "Standard",
                subtitle: resolvedModelID,
                compactLabel: "Standard · \(resolvedModelID)",
                currentLabel: "Cloud · Standard · \(resolvedModelID)",
                isAvailable: true,
                unavailableReason: nil
            )
        case .apiRealtime(let modelID):
            let resolvedModelID = nonEmptyModelID(modelID ?? realtimeStreamingModel)
            let modelLabel = resolvedModelID ?? "Provider default"
            let unavailableReason = AudioInputDevice
                .isSystemDefaultAndSystemAudio(selectedMicrophoneID)
                ? "Realtime is unavailable with Microphone + System Audio"
                : nil
            return TranscriptionChoiceDisplay(
                choice: .apiRealtime(modelID: resolvedModelID),
                section: "Cloud",
                title: "Realtime",
                subtitle: modelLabel,
                compactLabel: "Realtime · \(modelLabel)",
                currentLabel: "Cloud · Realtime · \(modelLabel)",
                isAvailable: unavailableReason == nil,
                unavailableReason: unavailableReason
            )
        case .nativeWhisper:
            let unavailableReason = hasNativeLocalWhisperModel ? nil : "Install the native Local Whisper model to use this option"
            return TranscriptionChoiceDisplay(
                choice: nativeWhisperChoice,
                section: "On This Mac",
                title: "Native Whisper",
                subtitle: nativeWhisperDisplayName,
                compactLabel: "Native Whisper · \(nativeWhisperDisplayName)",
                currentLabel: "On This Mac · Native Whisper · \(nativeWhisperDisplayName)",
                isAvailable: unavailableReason == nil,
                unavailableReason: unavailableReason
            )
        case .legacyMlxWhisper(let model):
            let unavailableReason = model.isInstalled ? nil : "Install \(model.displayName) in Settings to use this option"
            return TranscriptionChoiceDisplay(
                choice: .legacyMlxWhisper(model: model),
                section: "On This Mac",
                title: "Legacy mlx-whisper",
                subtitle: model.displayName,
                compactLabel: "Legacy · \(model.displayName)",
                currentLabel: "On This Mac · Legacy · \(model.displayName)",
                isAvailable: unavailableReason == nil,
                unavailableReason: unavailableReason
            )
        case .localAI(let modelID):
            let model = LocalAIModelCatalog.model(id: modelID)
            let name = model?.displayName ?? modelID
            let unavailableReason: String? = if let model, model.supportsTranscription {
                if !isLocalAIModelAvailable(model) {
                    "This Mac does not meet the model's requirements"
                } else if !isLocalAITranscriptionModelUsable(modelID) {
                    "Download this model in Settings to use this option"
                } else {
                    nil
                }
            } else {
                "This model is no longer available for transcription"
            }
            return TranscriptionChoiceDisplay(
                choice: .localAI(modelID: modelID),
                section: "On This Mac",
                title: "Local AI",
                subtitle: name,
                compactLabel: "Local AI · \(name)",
                currentLabel: "On This Mac · Local AI · \(name)",
                isAvailable: unavailableReason == nil,
                unavailableReason: unavailableReason
            )
        case .appleLive:
            let unavailableReason = AudioInputDevice.isSystemDefaultAndSystemAudio(selectedMicrophoneID)
                ? "Apple Live is unavailable with Microphone + System Audio"
                : nil
            return TranscriptionChoiceDisplay(
                choice: .appleLive,
                section: "On This Mac",
                title: "Apple Live",
                subtitle: "Apple Speech",
                compactLabel: "Apple Live · Apple Speech",
                currentLabel: "On This Mac · Apple Live · Apple Speech",
                isAvailable: unavailableReason == nil,
                unavailableReason: unavailableReason
            )
        }
    }

    func audioImportLabel(for mode: NoteBrowserTranscriptionMode) -> String {
        switch mode {
        case .apiStandard, .apiRealtime: return "API Standard"
        case .localWhisper, .localAppleLive: return "Local Whisper"
        }
    }

    var hasTranscriptionAPIKey: Bool {
        !resolvedTranscriptionAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasNativeLocalWhisperModel: Bool {
        nativeWhisperInstallStatus == .ready
    }

    var installedLegacyLocalWhisperModels: [TranscriptionModel] {
        TranscriptionModel.all.filter { !$0.isAppleSpeech && $0.isInstalled }
    }

    var hasAnyLocalWhisperModel: Bool {
        hasNativeLocalWhisperModel || !installedLegacyLocalWhisperModels.isEmpty
    }

    var hasInstalledLocalWhisperModel: Bool {
        if useLegacyMlxWhisper {
            return hasLegacyLocalWhisperModel
        }
        return hasNativeLocalWhisperModel
    }

    var hasLegacyLocalWhisperModel: Bool {
        !installedLegacyLocalWhisperModels.isEmpty
    }

    private var apiStandardChoice: TranscriptionBackendChoice {
        .apiStandard(modelID: resolvedStandardTranscriptionModelID)
    }

    private var apiRealtimeChoice: TranscriptionBackendChoice {
        .apiRealtime(modelID: resolvedRealtimeStreamingModelID)
    }

    private var nativeWhisperChoice: TranscriptionBackendChoice {
        .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
    }

    /// Transcription-capable Local AI models this Mac can run, installed or not.
    @MainActor
    var localAITranscriptionChoices: [TranscriptionBackendChoice] {
        LocalAIModelCatalog.transcriptionModels
            .filter { isLocalAIModelAvailable($0) }
            .map { .localAI(modelID: $0.id) }
    }

    @MainActor
    func isLocalAITranscriptionModelReady(_ modelID: String) -> Bool {
        guard let model = LocalAIModelCatalog.model(id: modelID),
              model.supportsTranscription,
              isLocalAIModelAvailable(model),
              !localAIWorkflow.isDeletionRequested(modelID) else {
            return false
        }
        return localAIInstallState(for: model).status.isUsable
    }

    /// Ready, or not yet checked. Install status is verified in the
    /// background after launch (checksums take a while); until then a saved
    /// Local AI choice stays usable, and a missing package is reported when
    /// the runtime starts the model.
    @MainActor
    func isLocalAITranscriptionModelUsable(_ modelID: String) -> Bool {
        guard localAIWorkflow.state.hasCompletedInitialStatusRefresh else {
            guard let model = LocalAIModelCatalog.model(id: modelID) else {
                return false
            }
            return model.supportsTranscription
                && isLocalAIModelAvailable(model)
                && !localAIWorkflow.isDeletionRequested(modelID)
        }
        return isLocalAITranscriptionModelReady(modelID)
    }

    @MainActor
    var audioImportLocalAIModels: [AudioImportLocalAIModel] {
        LocalAIModelCatalog.transcriptionModels
            .filter { isLocalAIModelAvailable($0) }
            .map {
                AudioImportLocalAIModel(
                    id: $0.id,
                    displayName: $0.displayName,
                    isReady: isLocalAITranscriptionModelReady($0.id)
                )
            }
    }

    /// A Local AI model the user picked for transcription while it was still
    /// downloading. Applied when its install finishes, like Native Whisper.
    @Published var pendingLocalAITranscriptionModelID: String?

    @MainActor
    func selectLocalAITranscriptionModel(_ modelID: String) {
        guard let model = LocalAIModelCatalog.model(id: modelID),
              model.supportsTranscription,
              isLocalAIModelAvailable(model) else {
            return
        }
        if isLocalAITranscriptionModelReady(modelID) {
            pendingLocalAITranscriptionModelID = nil
            setNoteBrowserTranscriptionChoice(.localAI(modelID: modelID))
            transcriptionEnabled = true
            return
        }
        pendingLocalAITranscriptionModelID = modelID
        installLocalAIModel(model)
    }

    /// Enabled features whose Local AI model differs from transcription's, so
    /// each recording reloads a model. Settings shows a hint for these.
    @MainActor
    var localAIModelReloadHintFeatures: [String] {
        guard useLocalTranscription,
              let transcriptionModelID = localAITranscriptionModelID else {
            return []
        }
        let features: [(AIProcessingFeature, String, Bool)] = [
            (.postProcessing, "Post-processing", !disablePostProcessing),
            (.context, "Context", !disableContextCapture),
            (.meetingSummary, "Meeting Summary", !disableMeetingSummary)
        ]
        return features.compactMap { feature, label, enabled in
            guard enabled,
                  case .localAI(let modelID) = currentAIProcessingChoice(for: feature),
                  modelID != transcriptionModelID else {
                return nil
            }
            return label
        }
    }

    private var nativeWhisperDisplayName: String {
        NativeWhisperModelCatalog.recommended.displayName
    }

    private var nativeLocalWhisperSelectionModel: TranscriptionModel {
        TranscriptionModel.find(id: "mlx-community/whisper-large-v3-turbo")
    }

    private var resolvedStandardTranscriptionModelID: String {
        nonEmptyModelID(transcriptionModel) ?? Self.defaultTranscriptionModel
    }

    private var resolvedRealtimeStreamingModelID: String? {
        nonEmptyModelID(realtimeStreamingModel)
    }

    private var resolvedPostProcessingCloudModelID: String {
        nonEmptyModelID(postProcessingModel) ?? Self.defaultPostProcessingModel
    }

    private var resolvedContextCloudModelID: String {
        nonEmptyModelID(contextModel) ?? Self.defaultContextModel
    }

    private var resolvedMeetingSummaryCloudModelID: String {
        nonEmptyModelID(meetingSummaryModel) ?? Self.defaultMeetingSummaryModel
    }

    private func resolvedCloudModelID(
        for feature: AIProcessingFeature
    ) -> String {
        switch feature {
        case .postProcessing:
            return resolvedPostProcessingCloudModelID
        case .context:
            return resolvedContextCloudModelID
        case .meetingSummary:
            return resolvedMeetingSummaryCloudModelID
        }
    }

    private func nonEmptyModelID(_ modelID: String) -> String? {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    @MainActor
    func refreshNativeWhisperInstallStatus() {
        nativeWhisperWorkflow.refreshInstallStatus()
        scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()
    }

    @MainActor
    func installNativeWhisperModel(autoSelectWhenReady: Bool = true) {
        guard !isModelTerminationCleanupPending else { return }
        if autoSelectWhenReady {
            pendingNativeWhisperAutoSelectionModelID = NativeWhisperModelCatalog.recommended.id
        }
        nativeWhisperWorkflow.startInstall()
    }

    @MainActor
    func waitForNativeWhisperInstallToQuiesce() async {
        await nativeWhisperWorkflow.waitUntilQuiesced()
    }

    @MainActor
    func cancelNativeWhisperAutoSelection() {
        pendingNativeWhisperAutoSelectionModelID = nil
    }

    /// Settings arms a Native Whisper pick that still needs its download, so
    /// the download applies it like the Download button does.
    @MainActor
    func armNativeWhisperAutoSelection() {
        guard !isModelTerminationCleanupPending, !hasNativeLocalWhisperModel else { return }
        pendingNativeWhisperAutoSelectionModelID = NativeWhisperModelCatalog.recommended.id
    }

    /// Settings marks a Local AI pick that still needs its download, like the
    /// AI pickers, so it applies once downloaded.
    @MainActor
    func markLocalAITranscriptionModelPending(_ modelID: String) {
        guard let model = LocalAIModelCatalog.model(id: modelID),
              model.supportsTranscription,
              isLocalAIModelAvailable(model),
              !localAIWorkflow.isDeletionRequested(modelID),
              !isLocalAITranscriptionModelUsable(modelID) else {
            return
        }
        pendingLocalAITranscriptionModelID = modelID
    }

    /// Stops a pending Local AI transcription choice from applying when its
    /// download finishes. The download itself continues, like Native Whisper.
    @MainActor
    func cancelLocalAITranscriptionAutoSelection() {
        pendingLocalAITranscriptionModelID = nil
    }

    @MainActor
    func cancelNativeWhisperInstall() {
        pendingNativeWhisperAutoSelectionModelID = nil
        dropModelPopoverTurnOn(modelID: NativeWhisperModelCatalog.recommended.id)
        nativeWhisperWorkflow.cancelInstall()
    }

    @MainActor
    func deleteNativeWhisperModel() {
        nativeWhisperWorkflow.deleteModel()
        scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()
    }

    @MainActor
    private func applyNativeWhisperModelWorkflowEvent(
        _ event: NativeWhisperModelWorkflowEvent
    ) {
        switch event {
        case .stateChanged(let state):
            update(\AppState.nativeWhisperInstallStatus, to: state.installStatus)
            update(\AppState.nativeWhisperInstallProgress, to: state.installProgress)
            update(\AppState.isInstallingNativeWhisper, to: state.isInstalling)
            update(\AppState.nativeWhisperInstallError, to: state.installError)
            update(\AppState.nativeWhisperInstallIssue, to: state.installIssue)

        case .installCompleted(let outcome):
            scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration()
            switch outcome {
            case .succeeded:
                if pendingNativeWhisperAutoSelectionModelID
                    == NativeWhisperModelCatalog.recommended.id {
                    setNoteBrowserTranscriptionChoice(
                        .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
                    )
                    if takeModelPopoverTurnOn(.transcription, modelID: NativeWhisperModelCatalog.recommended.id) {
                        transcriptionEnabled = true
                    }
                }
                pendingNativeWhisperAutoSelectionModelID = nil
            case .cancelled, .failed:
                pendingNativeWhisperAutoSelectionModelID = nil
                dropModelPopoverTurnOn(modelID: NativeWhisperModelCatalog.recommended.id)
            }
        }
    }

    @MainActor
    func audioImportConfiguration(
        for mode: NoteBrowserTranscriptionMode
    ) -> AudioImportTranscriptionConfiguration {
        audioImportConfiguration(for: preferredAudioImportChoice(for: mode))
    }

    @MainActor
    func audioImportConfiguration(
        for choice: TranscriptionBackendChoice
    ) -> AudioImportTranscriptionConfiguration {
        switch choice {
        case .apiStandard(let modelID):
            let resolvedModelID = nonEmptyModelID(modelID) ?? resolvedStandardTranscriptionModelID
            return AudioImportTranscriptionConfiguration(
                mode: .apiStandard,
                useLocalTranscription: false,
                localTranscriptionModel: localTranscriptionModel,
                useLegacyMlxWhisper: false,
                transcriptionModel: resolvedModelID
            )
        case .apiRealtime:
            return audioImportConfiguration(for: apiStandardChoice)
        case .nativeWhisper:
            return AudioImportTranscriptionConfiguration(
                mode: .localWhisper,
                useLocalTranscription: true,
                localTranscriptionModel: nativeLocalWhisperSelectionModel,
                useLegacyMlxWhisper: false,
                transcriptionModel: resolvedStandardTranscriptionModelID
            )
        case .legacyMlxWhisper(let model):
            return AudioImportTranscriptionConfiguration(
                mode: .localWhisper,
                useLocalTranscription: true,
                localTranscriptionModel: model,
                useLegacyMlxWhisper: true,
                transcriptionModel: resolvedStandardTranscriptionModelID
            )
        case .localAI:
            return AudioImportTranscriptionConfiguration(
                mode: .localWhisper,
                useLocalTranscription: true,
                localTranscriptionModel: nativeLocalWhisperSelectionModel,
                useLegacyMlxWhisper: false,
                transcriptionModel: resolvedStandardTranscriptionModelID
            )
        case .appleLive:
            return audioImportConfiguration(for: preferredAudioImportChoice(for: .localWhisper))
        }
    }

    @MainActor
    func isNoteBrowserTranscriptionModeAvailable(_ mode: NoteBrowserTranscriptionMode) -> Bool {
        switch mode {
        case .apiStandard:
            return true
        case .apiRealtime:
            return !AudioInputDevice.isSystemDefaultAndSystemAudio(selectedMicrophoneID)
        case .localWhisper:
            return hasAnyLocalWhisperModel
        case .localAppleLive:
            return !AudioInputDevice.isSystemDefaultAndSystemAudio(selectedMicrophoneID)
        }
    }

    @MainActor
    func isNoteBrowserTranscriptionChoiceAvailable(_ choice: TranscriptionBackendChoice) -> Bool {
        noteBrowserTranscriptionDisplay(for: choice).isAvailable
    }

    @MainActor
    func isNoteBrowserTranscriptionChoiceReady(
        _ choice: TranscriptionBackendChoice
    ) -> Bool {
        guard isNoteBrowserTranscriptionChoiceAvailable(choice) else {
            return false
        }
        return !choice.usesCloudAPI || hasTranscriptionAPIKey
    }

    @MainActor
    func setNoteBrowserTranscriptionMode(_ mode: NoteBrowserTranscriptionMode) {
        setNoteBrowserTranscriptionChoice(preferredNoteBrowserTranscriptionChoice(for: mode))
    }

    @MainActor
    func setNoteBrowserTranscriptionChoice(_ choice: TranscriptionBackendChoice) {
        applyNoteBrowserTranscriptionChoice(normalizedNoteBrowserTranscriptionChoice(choice))
    }

    @MainActor
    func setNoteBrowserTranscriptionSelection(
        _ choice: TranscriptionBackendChoice?
    ) {
        guard let choice else {
            transcriptionEnabled = false
            return
        }
        guard isNoteBrowserTranscriptionChoiceReady(choice) else { return }
        // An explicit pick wins over one still waiting for its download.
        cancelLocalAITranscriptionAutoSelection()
        cancelNativeWhisperAutoSelection()
        setNoteBrowserTranscriptionChoice(choice)
        transcriptionEnabled = true
    }

    // MARK: Model popover

    /// The model whose download turns its feature on when it finishes:
    /// pressing Download in the model popover asks for the feature too. Turning
    /// the feature off anywhere, Settings included, drops it.
    private var modelPopoverTurnOnWhenReady: [ModelFeatureTab: String] = [:]

    /// The transcription model stays as it is while it may be in use.
    var isTranscriptionModelPickLocked: Bool { isRecording || isTranscribing }

    @MainActor
    func isModelPopoverFeatureOn(_ tab: ModelFeatureTab) -> Bool {
        switch tab {
        case .transcription: return transcriptionEnabled
        case .postProcessing: return !disablePostProcessing
        case .meetingSummary: return !disableMeetingSummary
        case .speakers: return !disableSpeakerLabels
        }
    }

    /// False when it can't turn on because its chosen model can't run yet.
    @MainActor
    @discardableResult
    func setModelPopoverFeature(_ tab: ModelFeatureTab, isOn: Bool) -> Bool {
        if tab == .transcription, isTranscriptionModelPickLocked { return true }
        if !isOn {
            // Off also means a download that finishes later doesn't turn it
            // back on or change its model.
            modelPopoverTurnOnWhenReady[tab] = nil
            switch tab {
            case .transcription:
                cancelLocalAITranscriptionAutoSelection()
                cancelNativeWhisperAutoSelection()
                transcriptionEnabled = false
            case .postProcessing:
                discardPendingLocalAISelection(for: .postProcessing)
                disablePostProcessing = true
            case .meetingSummary:
                discardPendingLocalAISelection(for: .meetingSummary)
                disableMeetingSummary = true
            case .speakers:
                disableSpeakerLabels = true
                speakerLabels.cancelWaiting()
            }
            return true
        }
        switch tab {
        case .transcription:
            guard isNoteBrowserTranscriptionChoiceReady(currentNoteBrowserTranscriptionChoice) else { return false }
            transcriptionEnabled = true
        case .postProcessing:
            return turnOnWithCurrentChoice(.postProcessing)
        case .meetingSummary:
            return turnOnWithCurrentChoice(.meetingSummary)
        case .speakers:
            // The speaker button asks for the model when it's missing.
            disableSpeakerLabels = false
        }
        return true
    }

    @MainActor
    private func turnOnWithCurrentChoice(_ feature: AIProcessingFeature) -> Bool {
        guard isAIProcessingChoiceReady(currentAIProcessingChoice(for: feature), for: feature) else { return false }
        setAIProcessingFeatureEnabled(true, for: feature)
        return true
    }

    @MainActor
    func modelPopoverRows(for tab: ModelFeatureTab) -> [ModelPopoverRow] {
        switch tab {
        case .transcription:
            let displays = noteBrowserTranscriptionChoiceDisplays
            return ModelListSection.inOrder.flatMap(displays.inListOrder).map { display in
                let download: (state: ModelPopoverRowState?, issue: QuillUserIssueRecord?)
                switch display.choice {
                case .nativeWhisper: download = nativeWhisperPopoverDownload
                case .localAI(let modelID): download = localAIPopoverDownload(modelID)
                case .apiStandard, .apiRealtime, .legacyMlxWhisper, .appleLive: download = (nil, nil)
                }
                let isReady = isNoteBrowserTranscriptionChoiceReady(display.choice)
                return ModelPopoverRow(
                    id: display.choice.id,
                    title: display.localizedCompactLabel(),
                    section: display.section,
                    isSelected: transcriptionEnabled && currentNoteBrowserTranscriptionChoice == display.choice,
                    state: download.state ?? (isReady ? .ready : .unavailable(
                        reason: display.choice.usesCloudAPI && !hasTranscriptionAPIKey
                            ? localizedCatalogString("API key required")
                            : display.localizedUnavailableReason())),
                    issue: download.issue
                )
            }
        case .postProcessing: return aiProcessingPopoverRows(for: .postProcessing)
        case .meetingSummary: return aiProcessingPopoverRows(for: .meetingSummary)
        case .speakers:
            let state: ModelPopoverRowState
            switch speakerLabels.model {
            case .installed: state = .ready
            case .downloading(let bytes):
                state = .downloading(LocalAIDownloadProgress(
                    downloadedBytes: bytes, totalBytes: SpeakerLabelModel.totalBytes))
            case .notInstalled: state = .needsDownload(bytes: SpeakerLabelModel.totalBytes)
            }
            return [ModelPopoverRow(
                id: "speakers",
                title: SpeakerLabelModel.displayName,
                section: "On This Mac",
                isSelected: !disableSpeakerLabels && state == .ready,
                state: state,
                errorMessage: speakerLabels.modelError.map(SpeakerLabelSettingsSection.message)
            )]
        }
    }

    @MainActor
    private func aiProcessingPopoverRows(for feature: AIProcessingFeature) -> [ModelPopoverRow] {
        let isOn = feature == .postProcessing ? !disablePostProcessing : !disableMeetingSummary
        let displays = aiProcessingChoiceDisplays(for: feature)
        return ModelListSection.inOrder.flatMap(displays.inListOrder).map { display in
            var download: (state: ModelPopoverRowState?, issue: QuillUserIssueRecord?) = (nil, nil)
            if display.isAvailable, case .localAI(let modelID) = display.choice {
                download = localAIPopoverDownload(modelID)
            }
            let isReady = display.isAvailable && isAIProcessingChoiceReady(display.choice, for: feature)
            let reason = display.choice.isLocal
                ? display.unavailableReason
                : localizedCatalogString("API key required")
            return ModelPopoverRow(
                id: display.choice.id,
                title: display.title,
                section: display.section,
                isSelected: isOn && currentAIProcessingChoice(for: feature) == display.choice,
                state: download.state ?? (isReady ? .ready : .unavailable(reason: reason)),
                issue: download.issue
            )
        }
    }

    /// A Local AI model's download, or no state when it needs none or can't
    /// be offered. Before the launch check ends, nothing offers a download.
    @MainActor
    private func localAIPopoverDownload(
        _ modelID: String
    ) -> (state: ModelPopoverRowState?, issue: QuillUserIssueRecord?) {
        guard let model = LocalAIModelCatalog.model(id: modelID), isLocalAIModelAvailable(model) else {
            return (nil, nil)
        }
        let install = localAIInstallState(for: model)
        // An update keeps the earlier files working (#913), so it still picks.
        guard !install.status.isUsable else { return (nil, nil) }
        if install.isInstalling { return (.downloading(install.progress), nil) }
        guard localAIWorkflow.state.hasCompletedInitialStatusRefresh,
              !localAIWorkflow.isDeletionRequested(modelID) else {
            return (nil, nil)
        }
        return (.needsDownload(bytes: model.approximateBytes), install.issue)
    }

    @MainActor
    private var nativeWhisperPopoverDownload: (state: ModelPopoverRowState?, issue: QuillUserIssueRecord?) {
        if isInstallingNativeWhisper {
            let progress = nativeWhisperInstallProgress
            return (.downloading(LocalAIDownloadProgress(
                downloadedBytes: progress.downloadedBytes,
                totalBytes: progress.totalBytes,
                isCancelled: progress.isCancelled
            )), nil)
        }
        guard !hasNativeLocalWhisperModel else { return (nil, nil) }
        return (
            .needsDownload(bytes: NativeWhisperModelCatalog.recommended.approximateBytes),
            nativeWhisperInstallIssue
        )
    }

    /// Picking a model that can run also turns its feature on.
    @MainActor
    func pickModelPopoverRow(_ rowID: String, for tab: ModelFeatureTab) {
        guard modelPopoverRows(for: tab).first(where: { $0.id == rowID })?.state == .ready else { return }
        switch tab {
        case .transcription:
            guard !isTranscriptionModelPickLocked,
                  let display = noteBrowserTranscriptionChoiceDisplays.first(where: { $0.choice.id == rowID }) else {
                return
            }
            modelPopoverTurnOnWhenReady[tab] = nil
            setNoteBrowserTranscriptionSelection(display.choice)
        case .postProcessing: pickAIProcessingPopoverRow(rowID, for: .postProcessing, tab: tab)
        case .meetingSummary: pickAIProcessingPopoverRow(rowID, for: .meetingSummary, tab: tab)
        case .speakers: disableSpeakerLabels = false
        }
    }

    @MainActor
    private func pickAIProcessingPopoverRow(
        _ rowID: String,
        for feature: AIProcessingFeature,
        tab: ModelFeatureTab
    ) {
        guard let display = aiProcessingChoiceDisplays(for: feature).first(where: { $0.choice.id == rowID }) else {
            return
        }
        modelPopoverTurnOnWhenReady[tab] = nil
        selectAIProcessingBackendChoice(display.choice, for: feature)
        guard currentAIProcessingChoice(for: feature) == display.choice else { return }
        setAIProcessingFeatureEnabled(true, for: feature)
    }

    /// Downloads a model and, once it's ready, uses it and turns its feature
    /// on. Until then the feature keeps its model and its switch.
    @MainActor
    func downloadModelPopoverRow(_ rowID: String, for tab: ModelFeatureTab) {
        guard let row = modelPopoverRows(for: tab).first(where: { $0.id == rowID }),
              case .needsDownload = row.state else { return }
        switch tab {
        case .transcription:
            guard !isTranscriptionModelPickLocked,
                  let choice = noteBrowserTranscriptionChoiceDisplays.first(where: { $0.choice.id == rowID })?.choice else {
                return
            }
            // The last model asked for wins over one still downloading.
            cancelLocalAITranscriptionAutoSelection()
            cancelNativeWhisperAutoSelection()
            switch choice {
            case .nativeWhisper:
                modelPopoverTurnOnWhenReady[tab] = NativeWhisperModelCatalog.recommended.id
                installNativeWhisperModel()
            case .localAI(let modelID):
                modelPopoverTurnOnWhenReady[tab] = modelID
                selectLocalAITranscriptionModel(modelID)
            case .apiStandard, .apiRealtime, .legacyMlxWhisper, .appleLive:
                break
            }
        case .postProcessing, .meetingSummary:
            let feature: AIProcessingFeature = tab == .postProcessing ? .postProcessing : .meetingSummary
            guard case .localAI(let modelID)? = aiProcessingChoiceDisplays(for: feature)
                    .first(where: { $0.choice.id == rowID })?.choice,
                  let model = LocalAIModelCatalog.model(id: modelID) else { return }
            // A replaced model downloads its replacement (#917).
            modelPopoverTurnOnWhenReady[tab] = LocalAIModelCatalog.replacement(for: model)?.id ?? modelID
            installLocalAIModel(model, autoSelectFor: feature)
        case .speakers:
            disableSpeakerLabels = false
            speakerLabels.installModel()
        }
    }

    @MainActor
    func cancelModelPopoverDownload(_ rowID: String, for tab: ModelFeatureTab) {
        let localModelID: String?
        switch tab {
        case .transcription:
            switch noteBrowserTranscriptionChoiceDisplays.first(where: { $0.choice.id == rowID })?.choice {
            case .nativeWhisper?:
                cancelNativeWhisperInstall()
                return
            case .localAI(let modelID)?: localModelID = modelID
            default: localModelID = nil
            }
        case .postProcessing, .meetingSummary:
            let feature: AIProcessingFeature = tab == .postProcessing ? .postProcessing : .meetingSummary
            let choice = aiProcessingChoiceDisplays(for: feature).first { $0.choice.id == rowID }?.choice
            if case .localAI(let modelID)? = choice { localModelID = modelID } else { localModelID = nil }
        case .speakers:
            speakerLabels.cancelModelInstall()
            return
        }
        guard let model = localModelID.flatMap(LocalAIModelCatalog.model(id:)) else { return }
        cancelLocalAIInstall(model)
    }

    /// Its download was cancelled or failed: a later one, which Settings may
    /// start, leaves the switch as it is.
    private func dropModelPopoverTurnOn(modelID: String) {
        modelPopoverTurnOnWhenReady = modelPopoverTurnOnWhenReady.filter { $0.value != modelID }
    }

    /// Whether the model popover's Download asked for the feature too.
    @MainActor
    private func takeModelPopoverTurnOn(_ tab: ModelFeatureTab, modelID: String) -> Bool {
        guard modelPopoverTurnOnWhenReady[tab] == modelID else { return false }
        modelPopoverTurnOnWhenReady[tab] = nil
        return true
    }

    @MainActor
    func setSettingsTranscriptionEnabled(_ isEnabled: Bool) {
        guard isEnabled else {
            transcriptionEnabled = false
            return
        }
        guard let readyChoice = readyNoteBrowserTranscriptionChoice(
            preferred: currentNoteBrowserTranscriptionChoice
        ) else {
            transcriptionEnabled = false
            return
        }
        applyNoteBrowserTranscriptionChoice(readyChoice)
        transcriptionEnabled = true
    }

    @MainActor
    private func readyNoteBrowserTranscriptionChoice(
        preferred: TranscriptionBackendChoice
    ) -> TranscriptionBackendChoice? {
        if isNoteBrowserTranscriptionChoiceReady(preferred) {
            return preferred
        }
        let currentChoice = currentNoteBrowserTranscriptionChoice
        if isNoteBrowserTranscriptionChoiceReady(currentChoice) {
            return currentChoice
        }
        return noteBrowserFallbackChoices(for: preferred)
            .first(where: isNoteBrowserTranscriptionChoiceReady)
    }

    @MainActor
    func applySetupProcessingPreset(_ preset: SetupFlow.ProcessingPreset) {
        switch preset {
        case .recordOnly:
            transcriptionEnabled = false
        case .localAppleSpeech:
            transcriptionEnabled = true
            setNoteBrowserTranscriptionChoice(.appleLive)
            disablePostProcessing = true
            disableContextCapture = true
        case .localNativeWhisper:
            transcriptionEnabled = true
            setNoteBrowserTranscriptionChoice(
                .nativeWhisper(modelID: NativeWhisperModelCatalog.recommended.id)
            )
            disablePostProcessing = true
            disableContextCapture = true
        case .localAIModel(let id):
            // Like Native Whisper, onboarding sets up transcription only; AI
            // cleanup and Context stay off until the user turns them on.
            selectLocalAITranscriptionModel(id)
            disablePostProcessing = true
            disableContextCapture = true
        case .legacyMlxWhisper(let modelID):
            // Only offered to someone already on it: AI cleanup and Context
            // stay as they are.
            transcriptionEnabled = true
            setNoteBrowserTranscriptionChoice(.legacyMlxWhisper(model: TranscriptionModel.find(id: modelID)))
        case .apiStandard:
            transcriptionEnabled = true
            setNoteBrowserTranscriptionChoice(
                .apiStandard(modelID: transcriptionModel)
            )
            disablePostProcessing = false
            disableContextCapture = false
        }
    }

    private func scheduleNoteBrowserTranscriptionModeNormalizationForSelectedInput() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                guard transcriptionEnabled,
                      !isApplyingNoteBrowserTranscriptionChoice else { return }
                normalizeNoteBrowserTranscriptionMode()
            }
        } else {
            Task { @MainActor [weak self] in
                guard let self,
                      self.transcriptionEnabled,
                      !self.isApplyingNoteBrowserTranscriptionChoice else { return }
                self.normalizeNoteBrowserTranscriptionMode()
            }
        }
    }

    private func scheduleNoteBrowserTranscriptionModeNormalizationForProviderConfiguration() {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                guard transcriptionEnabled,
                      !isApplyingNoteBrowserTranscriptionChoice,
                      !isRecording,
                      !isTranscribing else { return }
                normalizeNoteBrowserTranscriptionMode()
            }
        } else {
            Task { @MainActor [weak self] in
                guard let self,
                      self.transcriptionEnabled,
                      !self.isApplyingNoteBrowserTranscriptionChoice,
                      !self.isRecording,
                      !self.isTranscribing else { return }
                self.normalizeNoteBrowserTranscriptionMode()
            }
        }
    }

    @MainActor
    private func normalizeNoteBrowserTranscriptionMode() {
        let currentChoice = currentNoteBrowserTranscriptionChoice
        let normalizedChoice = normalizedNoteBrowserTranscriptionChoice(currentChoice)
        guard normalizedChoice != currentChoice else { return }
        guard isNoteBrowserTranscriptionChoiceReady(normalizedChoice) else {
            transcriptionEnabled = false
            return
        }
        applyNoteBrowserTranscriptionChoice(normalizedChoice)
    }

    @MainActor
    private func normalizedNoteBrowserTranscriptionChoice(_ choice: TranscriptionBackendChoice) -> TranscriptionBackendChoice {
        guard !isNoteBrowserTranscriptionChoiceAvailable(choice) else { return choice }
        return noteBrowserFallbackChoices(for: choice).first(where: isNoteBrowserTranscriptionChoiceAvailable) ?? choice
    }

    @MainActor
    private func preferredNoteBrowserTranscriptionChoice(for mode: NoteBrowserTranscriptionMode) -> TranscriptionBackendChoice {
        switch mode {
        case .apiStandard:
            return apiStandardChoice
        case .apiRealtime:
            return apiRealtimeChoice
        case .localWhisper:
            if let localAITranscriptionModelID {
                return .localAI(modelID: localAITranscriptionModelID)
            }
            if useLegacyMlxWhisper, !localTranscriptionModel.isAppleSpeech {
                return .legacyMlxWhisper(model: localTranscriptionModel)
            }
            return nativeWhisperChoice
        case .localAppleLive:
            return .appleLive
        }
    }

    @MainActor
    private func preferredAudioImportChoice(for mode: NoteBrowserTranscriptionMode) -> TranscriptionBackendChoice {
        switch mode {
        case .apiStandard, .apiRealtime:
            return apiStandardChoice
        case .localWhisper, .localAppleLive:
            if let localAITranscriptionModelID,
               isLocalAITranscriptionModelReady(localAITranscriptionModelID) {
                return .localAI(modelID: localAITranscriptionModelID)
            }
            if useLegacyMlxWhisper, !localTranscriptionModel.isAppleSpeech, localTranscriptionModel.isInstalled {
                return .legacyMlxWhisper(model: localTranscriptionModel)
            }
            if hasNativeLocalWhisperModel {
                return nativeWhisperChoice
            }
            if let legacyModel = installedLegacyLocalWhisperModels.first {
                return .legacyMlxWhisper(model: legacyModel)
            }
            return nativeWhisperChoice
        }
    }

    @MainActor
    private func noteBrowserFallbackChoices(for choice: TranscriptionBackendChoice) -> [TranscriptionBackendChoice] {
        let legacyChoices = installedLegacyLocalWhisperModels.map { TranscriptionBackendChoice.legacyMlxWhisper(model: $0) }
        let localAIChoices = localAITranscriptionChoices.filter { $0 != choice }
        switch choice {
        case .apiRealtime:
            return [apiStandardChoice, nativeWhisperChoice] + localAIChoices + legacyChoices + [.appleLive]
        case .apiStandard:
            return [nativeWhisperChoice] + localAIChoices + legacyChoices + [.appleLive, apiRealtimeChoice]
        case .appleLive:
            return [nativeWhisperChoice] + localAIChoices + legacyChoices + [apiStandardChoice, apiRealtimeChoice]
        case .nativeWhisper:
            return localAIChoices + legacyChoices + [apiStandardChoice, .appleLive, apiRealtimeChoice]
        case .localAI:
            // Never swap one Local AI model for another; fall back only to the
            // backends Native Whisper would.
            return [nativeWhisperChoice] + legacyChoices + [apiStandardChoice, .appleLive, apiRealtimeChoice]
        case .legacyMlxWhisper(let model):
            let sameLegacy = TranscriptionBackendChoice.legacyMlxWhisper(model: model)
            return [nativeWhisperChoice] + legacyChoices.filter { $0 != sameLegacy } + [apiStandardChoice, .appleLive, apiRealtimeChoice]
        }
    }

    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<AppState, Value>, to value: Value) {
        guard self[keyPath: keyPath] != value else { return }
        self[keyPath: keyPath] = value
    }

    @MainActor
    private func applyNoteBrowserTranscriptionChoice(_ choice: TranscriptionBackendChoice) {
        guard !isApplyingNoteBrowserTranscriptionChoice else { return }
        isApplyingNoteBrowserTranscriptionChoice = true
        defer { isApplyingNoteBrowserTranscriptionChoice = false }

        if case .localAI = choice {} else {
            update(\AppState.localAITranscriptionModelID, to: nil)
        }
        switch choice {
        case .localAI(let modelID):
            update(\AppState.useLocalTranscription, to: true)
            update(\AppState.realtimeStreamingEnabled, to: false)
            update(\AppState.useLegacyMlxWhisper, to: false)
            update(\AppState.localTranscriptionModel, to: nativeLocalWhisperSelectionModel)
            update(\AppState.localAITranscriptionModelID, to: modelID)
        case .apiStandard(let modelID):
            update(\AppState.transcriptionModel, to: nonEmptyModelID(modelID) ?? resolvedStandardTranscriptionModelID)
            update(\AppState.useLocalTranscription, to: false)
            update(\AppState.realtimeStreamingEnabled, to: false)
        case .apiRealtime(let modelID):
            if let modelID {
                update(\AppState.realtimeStreamingModel, to: modelID)
            }
            update(\AppState.useLocalTranscription, to: false)
            update(\AppState.realtimeStreamingEnabled, to: true)
        case .nativeWhisper:
            update(\AppState.useLocalTranscription, to: true)
            update(\AppState.realtimeStreamingEnabled, to: false)
            update(\AppState.localTranscriptionModel, to: nativeLocalWhisperSelectionModel)
            update(\AppState.useLegacyMlxWhisper, to: false)
        case .legacyMlxWhisper(let model):
            update(\AppState.useLocalTranscription, to: true)
            update(\AppState.realtimeStreamingEnabled, to: false)
            update(\AppState.localTranscriptionModel, to: model)
            update(\AppState.useLegacyMlxWhisper, to: true)
            update(\AppState.showLegacyMlxWhisperOptions, to: true)
        case .appleLive:
            update(\AppState.useLocalTranscription, to: true)
            update(\AppState.realtimeStreamingEnabled, to: false)
            update(\AppState.localTranscriptionModel, to: .find(id: "apple-speech"))
            update(\AppState.useLegacyMlxWhisper, to: false)
        }
    }

    @MainActor
    func setGoogleCalendarSelected(_ calendarID: String, isSelected: Bool, accountKey: String) {
        guard var selected = googleAccount(accountKey)?.selectedCalendarIDs else { return }
        if isSelected {
            selected.insert(calendarID)
        } else {
            selected.remove(calendarID)
        }
        setGoogleCalendarSelection(selected, accountKey: accountKey)
    }

    @MainActor
    func googleAccount(_ accountKey: String) -> GoogleCalendarAccountState? {
        googleCalendarAccounts.first { $0.id == accountKey }
    }

    @MainActor
    func availableGoogleCalendars(accountKey: String) -> [GoogleCalendarInfo] {
        availableGoogleCalendarsByAccount[accountKey] ?? []
    }

    /// Changes one account's status in place.
    @MainActor
    private func updateGoogleAccount(_ accountKey: String, _ change: (inout GoogleCalendarAccountState) -> Void) {
        guard let index = googleCalendarAccounts.firstIndex(where: { $0.id == accountKey }) else { return }
        change(&googleCalendarAccounts[index])
    }

    @MainActor
    private func saveGoogleCalendarAccounts() {
        GoogleCalendarAccountRecord.save(googleCalendarAccounts.map(\.record), to: .standard)
    }

    @MainActor
    func refreshAppleCalendarAuthorization() {
        let reported = AppleCalendarService.authorization()
        if reported == .granted {
            appleCalendarLastRequestDeclined = false
        }
        let authorization = AppleCalendarAuthorization.effective(
            reported: reported,
            lastRequestDeclined: appleCalendarLastRequestDeclined
        )
        if authorization != appleCalendarAuthorization {
            appleCalendarService.resetStore()
            appleCalendarAuthorization = authorization
        }
        if appleCalendarEnabled, appleCalendarAuthorization == .granted {
            reloadAppleCalendars()
        } else {
            scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: true)
        }
    }

    /// Asks for Calendar access when Quill does not have it yet; a declined
    /// request shows the Ask Again state on the Apple row. `isWanted` is
    /// asked after the prompt: setup may have moved on or closed meanwhile,
    /// and then nothing is connected.
    @MainActor
    func connectAppleCalendar(isWanted: @escaping @MainActor () -> Bool = { true }) {
        Task { @MainActor in
            if AppleCalendarService.authorization() != .granted {
                // Returns at once without a prompt when macOS already has a
                // decision; a false result shows the Ask Again state.
                let granted = await appleCalendarService.requestAccess()
                appleCalendarLastRequestDeclined = !granted
                guard isWanted() else {
                    refreshAppleCalendarAuthorization()
                    return
                }
            }
            appleCalendarEnabled = true
            UserDefaults.standard.set(true, forKey: Self.appleCalendarEnabledStorageKey)
            refreshAppleCalendarAuthorization()
            guard appleCalendarAuthorization == .granted else { return }
            if appleCalendarSelectedIDs.isEmpty {
                calendarSelectionSheetProvider = .apple
            }
        }
    }

    /// After Don't Allow, macOS neither lists Quill in the Calendars pane nor
    /// shows the prompt again, so reset Quill's own decision and ask again.
    /// Declining again leaves the row in the Ask Again state. `isWanted` is
    /// asked after the reset and after the prompt, before anything new
    /// shows: setup may have moved on or closed.
    @MainActor
    func askForAppleCalendarAccessAgain(isWanted: @escaping @MainActor () -> Bool = { true }) {
        guard !isAskingForAppleCalendarAccess else { return }
        isAskingForAppleCalendarAccess = true
        Task { @MainActor in
            defer { isAskingForAppleCalendarAccess = false }
            let isReset = await AppleCalendarAccessReset.run()
            guard isWanted() else {
                refreshAppleCalendarAuthorization()
                return
            }
            guard isReset else {
                // Without a reset macOS will not prompt again.
                guidePermission(.calendars)
                return
            }
            appleCalendarService.resetStore()
            let granted = await appleCalendarService.requestAccess()
            appleCalendarLastRequestDeclined = !granted
            refreshAppleCalendarAuthorization()
            guard isWanted() else { return }
            if appleCalendarAuthorization == .granted, appleCalendarSelectedIDs.isEmpty {
                calendarSelectionSheetProvider = .apple
            }
        }
    }

    @MainActor
    func disconnectAppleCalendar() {
        appleCalendarEnabled = false
        UserDefaults.standard.set(false, forKey: Self.appleCalendarEnabledStorageKey)
        appleCalendarSelectedIDs = []
        Self.saveStringSet([], forKey: Self.appleCalendarSelectedIDsStorageKey)
        availableAppleCalendars = []
        scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: true)
    }

    /// Selected calendars that are missing right now stay selected; event
    /// reads skip them until the Mac Calendar app lists them again.
    @MainActor
    func reloadAppleCalendars() {
        availableAppleCalendars = appleCalendarService.calendars()
        if AppleCalendarService.authorization() == .granted {
            markAppleCalendarChecked()
        }
        scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: true)
    }

    /// Records a successful read of the Mac Calendar app.
    @MainActor
    private func markAppleCalendarChecked() {
        let now = Date()
        if CalendarCheckTime.shouldUpdate(previous: appleCalendarLastCheckedAt, now: now) {
            appleCalendarLastCheckedAt = now
        }
    }

    @MainActor
    func setAppleCalendarSelected(_ calendarID: String, isSelected: Bool) {
        var selected = appleCalendarSelectedIDs
        if isSelected {
            selected.insert(calendarID)
        } else {
            selected.remove(calendarID)
        }
        setAppleCalendarSelection(selected)
    }

    /// Google Calendar left offline is checked again when the network returns.
    @MainActor
    private func observeNetworkReturn() {
        guard networkReturnObserver == nil else { return }
        networkReturnObserver = NotificationCenter.default.addObserver(
            forName: NetworkMonitor.didComeOnline,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.hasScheduledOfflineRecheck = false
                self.scheduleGoogleCalendarNetworkRecheck()
            }
        }
    }

    /// Checks Google again what was left waiting for the network: the
    /// calendar list when the status shows offline, and the reminders when
    /// their last refresh failed offline, even if another feature's problem
    /// is what the status shows (#491). The path can read online before DNS
    /// and routes work, so it waits a moment and tries once more. A newer
    /// check replaces one still waiting.
    @MainActor
    private func scheduleGoogleCalendarNetworkRecheck() {
        networkReturnCheck?.cancel()
        let checkID = UUID()
        networkReturnCheckID = checkID
        networkReturnCheck = Task { @MainActor [weak self] in
            await self?.runGoogleCalendarNetworkRecheck()
            // Done: a dropped connection may schedule the next one.
            if let self, self.networkReturnCheckID == checkID {
                self.networkReturnCheck = nil
            }
        }
    }

    @MainActor
    private func runGoogleCalendarNetworkRecheck() async {
        for delay in Self.googleCalendarNetworkRecheckDelays {
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled else { return }
            let rechecks = googleCalendarAccounts.map { account in
                (account.id, GoogleCalendarNetworkRecheck.next(
                    isConnected: true,
                    status: account.health.status,
                    remindersAwaitNetwork: googleRemindersAwaitNetworkKeys.contains(account.id)
                ))
            }
            guard rechecks.contains(where: { $0.1 != .nothing }) else { return }
            for (accountKey, recheck) in rechecks where recheck == .calendarList {
                startGoogleCalendarHealthCheck(accountKey: accountKey)
            }
            // A refresh still waiting on Google is left to finish.
            if rechecks.contains(where: { $0.1 == .reminders }),
               !calendarRecordingReminderScheduler.isFreshRefreshInFlight {
                scheduleCalendarRecordingReminderRefresh()
            }
        }
    }

    /// How Google Calendar requests read the network: before the monitor's
    /// first path update the network is unknown, so a timeout then is
    /// treated as offline, which is checked again, not as a Google problem.
    nonisolated static func googleCalendarNetworkIsOnline() -> Bool {
        NetworkMonitor.shared.isKnownOnline
    }

    @MainActor
    private func observeAppleCalendarChanges() {
        guard appleCalendarChangeObserver == nil else { return }
        // Any store: the store is recreated when access changes. Syncs post
        // bursts of changes, so wait for a quiet second before refreshing.
        appleCalendarChangeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.appleCalendarChangeDebounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    self?.refreshAppleCalendarAuthorization()
                    // An event added after the meeting reaches its note soon.
                    self?.lookUpRecentCalendarMatches(
                        minimumInterval: CalendarMatchLookup.calendarChangeInterval,
                        lookLaterIfSkipped: true
                    )
                }
            }
            self.appleCalendarChangeDebounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }
    }

    @MainActor
    func setGoogleCalendarSelection(_ calendarIDs: Set<String>, accountKey: String) {
        guard googleAccount(accountKey) != nil else { return }
        updateGoogleAccount(accountKey) { $0.selectedCalendarIDs = calendarIDs }
        saveGoogleCalendarAccounts()
        scheduleCalendarRecordingReminderRefresh()
        // Newly chosen calendars are read now, not after the 15 minutes.
        lookUpRecentCalendarMatches(minimumInterval: 0)
    }

    @MainActor
    func setAppleCalendarSelection(_ calendarIDs: Set<String>) {
        appleCalendarSelectedIDs = calendarIDs
        Self.saveStringSet(calendarIDs, forKey: Self.appleCalendarSelectedIDsStorageKey)
        scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: true)
        lookUpRecentCalendarMatches(minimumInterval: 0)
    }

    @MainActor
    func setCalendarRecordingReminderLeadTime(_ minutes: Int, isSelected: Bool) {
        var selection = Set(calendarRecordingReminderLeadMinutes)
        if isSelected {
            selection.insert(minutes)
        } else if selection.count > 1 {
            selection.remove(minutes)
        }
        let normalized = CalendarRecordingReminderScheduler.normalizedLeadMinutes(Array(selection))
        guard normalized != calendarRecordingReminderLeadMinutes else { return }
        calendarRecordingReminderLeadMinutes = normalized
    }

    @MainActor
    var googleCalendarOAuthConfiguration: GoogleCalendarOAuthConfiguration {
        GoogleCalendarOAuthConfiguration(
            builtInClientID: builtInGoogleCalendarClientID,
            builtInClientSecret: builtInGoogleCalendarClientSecret
        )
    }

    /// Disconnects one Google account: its token, selection, saved events,
    /// and calendars go; the other accounts stay (#929).
    @MainActor
    func disconnectGoogleCalendar(accountKey: String) {
        guard googleAccount(accountKey) != nil else { return }
        if pendingGoogleSignIn?.replacingAccountKey == accountKey {
            cancelGoogleCalendarConnection()
        }
        do {
            try Self.googleCalendarTokenKeychain.delete(GoogleCalendarTokenStore.keychainAccount(forAccountKey: accountKey))
        } catch {
            // The sign-in would stay behind a row that's gone; keep the row
            // so Disconnect can be tried again. Shown as a sign-in note,
            // which a status message doesn't hide.
            googleSignInMessage = GoogleSignInMessage(
                accountKey: accountKey,
                text: localizedCatalogString("Quill couldn't remove this account's sign-in from the Keychain. Try Disconnect again.")
            )
            return
        }
        googleCalendarAccounts.removeAll { $0.id == accountKey }
        saveGoogleCalendarAccounts()
        GoogleCalendarTokenKeychain.removeOrphanedLegacyItem(records: googleCalendarAccounts.map(\.record), keychain: Self.googleCalendarTokenKeychain)
        forgetGoogleAccountData(accountKey)
        if calendarSelectionSheetGoogleAccountKey == accountKey {
            calendarSelectionSheetGoogleAccountKey = nil
            if calendarSelectionSheetProvider == .google {
                calendarSelectionSheetProvider = nil
            }
        }
        if googleSignInMessage?.accountKey == accountKey {
            googleSignInMessage = nil
        }
        // Apple Calendar or another account may still be connected; this
        // stops reminders only when no source has a selected calendar.
        scheduleCalendarRecordingReminderRefresh()
    }

    @MainActor
    func cancelGoogleCalendarConnection() {
        googleCalendarConnectionTask?.cancel()
        googleCalendarConnectionTask = nil
        pendingGoogleSignIn = nil
    }

    @MainActor
    func dismissGoogleSignInMessage() {
        googleSignInMessage = nil
    }

    /// What Quill holds for an account besides its record. The generation
    /// moves so a fetch still running doesn't save its events.
    @MainActor
    private func forgetGoogleAccountData(_ accountKey: String) {
        availableGoogleCalendarsByAccount[accountKey] = nil
        googleReminderEventsCaches[accountKey] = nil
        googleRemindersAwaitNetworkKeys.remove(accountKey)
        busyGoogleAccountKeys.remove(accountKey)
        googleAccountGenerations[accountKey, default: 0] += 1
    }

    @MainActor
    func refreshGoogleCalendars(accountKey: String) {
        Task { [weak self] in
            await self?.loadGoogleCalendars(accountKey: accountKey, force: true)
        }
    }

    /// The Calendar tab reads an account's calendar list when it hasn't been
    /// read yet, or when a problem a list read can clear is showing
    /// (offline, or the list's own failure); otherwise the refresh button
    /// and coming back online keep it current.
    @MainActor
    func loadGoogleCalendarsIfNeeded() async {
        for account in googleCalendarAccounts {
            guard !busyGoogleAccountKeys.contains(account.id) else { continue }
            let health = account.health
            let listCanClear = health.status == .offline
                || (health.status != .healthy && health.affectedFeature == .calendarList)
            guard availableGoogleCalendars(accountKey: account.id).isEmpty || listCanClear else { continue }
            await loadGoogleCalendars(accountKey: account.id, force: true)
        }
    }

    @MainActor
    func startGoogleCalendarHealthCheck() {
        for account in googleCalendarAccounts {
            startGoogleCalendarHealthCheck(accountKey: account.id)
        }
    }

    @MainActor
    private func startGoogleCalendarHealthCheck(accountKey: String) {
        guard googleAccount(accountKey) != nil, !busyGoogleAccountKeys.contains(accountKey) else { return }
        Task { [weak self] in
            await self?.loadGoogleCalendars(accountKey: accountKey, force: true)
        }
    }

    /// Signs in to Google. `accountKey` is the account whose Reconnect
    /// started it; without one, an account is added (#929). Google shows
    /// its account chooser, and the account is known from its calendar
    /// list before anything is saved.
    @MainActor
    func connectGoogleCalendar(replacing accountKey: String? = nil) {
        guard pendingGoogleSignIn == nil else { return }
        let oauthConfiguration = googleCalendarOAuthConfiguration
        guard oauthConfiguration.isConfigured else {
            googleSignInMessage = GoogleSignInMessage(
                accountKey: accountKey,
                text: "Google Calendar sign-in is not configured. Bundled credentials are used by default; to use custom credentials, add both a client ID and client secret in Advanced settings."
            )
            return
        }
        let clientID = oauthConfiguration.clientID
        let clientSecret = oauthConfiguration.clientSecret
        pendingGoogleSignIn = PendingGoogleSignIn(replacingAccountKey: accountKey)
        googleSignInMessage = nil
        googleCalendarConnectionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let pkce = GoogleCalendarAuthService.makePKCEPair()
                let state = UUID().uuidString
                let receiver = try GoogleCalendarAuthService.LoopbackReceiver(state: state)
                defer { receiver.cancel() }
                receiver.start()
                let callbackURL = try await receiver.waitForCallbackURL()
                await MainActor.run {
                    GoogleCalendarAuthService.openAuthorizationPage(
                        clientID: clientID,
                        callbackURL: callbackURL,
                        codeChallenge: pkce.challenge,
                        state: state
                    )
                }
                let code = try await receiver.waitForCode()
                let token = try await GoogleCalendarAuthService.exchangeCode(
                    clientID: clientID,
                    clientSecret: clientSecret,
                    code: code,
                    codeVerifier: pkce.verifier,
                    redirectURI: callbackURL.absoluteString
                )
                // The calendar list names the account; nothing is saved
                // until it does.
                let calendars = try await Self.googleCalendarServiceFactory().fetchCalendars(accessToken: token.accessToken)
                try Task.checkCancellation()
                let primaryID = calendars.first(where: \.primary)?.id
                guard let newKey = GoogleCalendarAccountKey.make(primaryCalendarID: primaryID ?? token.accountEmail) else {
                    throw GoogleCalendarSignInError.noPrimaryCalendar
                }
                try await MainActor.run {
                    // Cancel runs on the main actor and clears the pending
                    // sign-in, so checking here can't miss one (#929).
                    guard let pending = self.pendingGoogleSignIn else { throw CancellationError() }
                    try Task.checkCancellation()
                    try self.adoptGoogleSignIn(
                        token: token,
                        calendars: calendars,
                        accountKey: newKey,
                        email: token.accountEmail ?? primaryID,
                        // Where the Reconnect belongs now, after any re-key.
                        replacing: pending.replacingAccountKey,
                        isSignIn: true
                    )
                }
            } catch {
                // Cancel already cleared the sign-in; a newer one may have
                // started since, so a cancelled one leaves everything alone.
                guard !GoogleSignInCancellation.isCancellation(error, taskIsCancelled: Task.isCancelled) else { return }
                await MainActor.run {
                    self.googleSignInMessage = .failure(error, pending: self.pendingGoogleSignIn, startedFor: accountKey)
                    self.pendingGoogleSignIn = nil
                    self.googleCalendarConnectionTask = nil
                }
            }
        }
    }

    /// Files a token under the account its calendar list named: a new row,
    /// a sign-in replaced, or a connection from before #929 learning its
    /// account. The token, then the list, then the old Keychain item.
    @MainActor
    func adoptGoogleSignIn(
        token: GoogleCalendarOAuthToken,
        calendars: [GoogleCalendarInfo],
        accountKey newKey: String,
        email: String?,
        replacing: String?,
        isSignIn: Bool
    ) throws {
        let (records, outcome) = GoogleCalendarAccountList.applySignIn(
            googleCalendarAccounts.map(\.record),
            accountKey: newKey,
            email: email,
            replacing: replacing,
            signedInCalendarIDs: isSignIn ? Set(calendars.map(\.id)) : nil
        )
        // Only a legacy account's token moves, and only when the legacy row
        // went into this account; any other account keeps its own item.
        let legacyWasTaken = !records.contains { $0.id == GoogleCalendarAccountKey.legacy }
            && googleCalendarAccounts.contains { $0.id == GoogleCalendarAccountKey.legacy }
        let movedFrom = replacing == GoogleCalendarAccountKey.legacy && legacyWasTaken
            ? GoogleCalendarAccountKey.legacy
            : nil
        try GoogleCalendarTokenKeychain.commit(
            token: GoogleCalendarAccountList.keepsExistingToken(
                isSignIn: isSignIn,
                outcome: outcome,
                existingStatus: googleAccount(newKey)?.health.status ?? .unknown
            ) ? nil : token,
            records: records,
            previousKey: movedFrom,
            newKey: newKey,
            defaults: .standard,
            keychain: Self.googleCalendarTokenKeychain
        )
        let previous = Dictionary(uniqueKeysWithValues: googleCalendarAccounts.map { ($0.id, $0) })
        googleCalendarAccounts = records.map { record in
            var state = previous[record.id] ?? GoogleCalendarAccountState(record: record)
            state.record = record
            return state
        }
        if let movedFrom, movedFrom != newKey {
            forgetGoogleAccountData(movedFrom)
            if !isSignIn, let pending = pendingGoogleSignIn {
                pendingGoogleSignIn = pending.movingAccount(from: movedFrom, to: newKey)
            }
            if calendarSelectionSheetGoogleAccountKey == movedFrom {
                calendarSelectionSheetGoogleAccountKey = newKey
            }
        }
        // Events saved under an earlier sign-in aren't this one's.
        forgetGoogleAccountData(newKey)
        availableGoogleCalendarsByAccount[newKey] = calendars
        updateGoogleAccount(newKey) { $0.health = .unknown }
        markGoogleCalendarHealthy(accountKey: newKey, feature: .calendarList)
        if isSignIn {
            pendingGoogleSignIn = nil
            googleCalendarConnectionTask = nil
            googleSignInCount += 1
            if outcome == .refreshedExisting, replacing != newKey, movedFrom == nil {
                googleSignInMessage = GoogleSignInMessage(
                    accountKey: newKey,
                    text: localizedCatalogFormat("%@ is already connected. Quill refreshed its sign-in.", googleAccount(newKey)?.email ?? newKey)
                )
            }
            if googleAccount(newKey)?.selectedCalendarIDs.isEmpty == true {
                calendarSelectionSheetGoogleAccountKey = newKey
                calendarSelectionSheetProvider = .google
            }
        }
        scheduleCalendarRecordingReminderRefresh()
        lookUpRecentCalendarMatches()
    }

    @Published var soundVolume: Float {
        didSet {
            UserDefaults.standard.set(soundVolume, forKey: soundVolumeStorageKey)
        }
    }

    private var precomputedMacros: [PrecomputedMacro] = []

    @Published var voiceMacros: [VoiceMacro] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(voiceMacros) {
                UserDefaults.standard.set(data, forKey: voiceMacrosStorageKey)
            }
            precomputeMacros()
        }
    }

    @Published var isRecording = false
    @Published var isTranscribing = false
    @Published var retryingItemIDs: Set<UUID> = []
    /// Notes whose recording is being recovered again from its journal.
    @Published var recoveringRecordingIDs: Set<UUID> = []

    // MARK: Warning banner dismissal (per note + issue code, invalidated by retry)

    /// A notice above a saved summary that can be dismissed: the shared
    /// table (QuillNoteSyncCore), the same as the iPhone's. Its raw values
    /// are part of the saved dismissal keys.
    typealias SummaryNoticeKind = NoteSummaryNotice

    // A per-note counter bumped every time that note is retried. Dismissals
    // are recorded against the generation they were dismissed at, so a later
    // retry (which may produce a different outcome) makes the banner
    // reappear if the warning condition still holds.
    @Published private(set) var noteRetryGenerationByID: [String: Int] = AppState.loadDictionary(
        forKey: AppState.noteRetryGenerationDefaultsKey
    )
    @Published private(set) var dismissedWarningBannerGeneration: [String: Int] = AppState.loadDictionary(
        forKey: AppState.dismissedWarningBannerGenerationDefaultsKey
    )

    /// Notices dismissed on a note on any device (#730), kept in the note
    /// store and synced. Unlike the banner dismissals above, these never
    /// come back, not even after a retry.
    @Published private(set) var dismissedNoticesByNoteID: [UUID: Set<String>] = [:]

    /// Notices dismissed on a note on any device while a condition holds
    /// (#745): the post-processing warning and the summary notices. Kept in
    /// the note store and synced. The local dismissals above and below stay
    /// for what was dismissed before, and for when the store can't save.
    @Published private(set) var noticeDismissalsByNoteID: [UUID: NoteNoticeDismissals] = [:]

    private static let noteRetryGenerationDefaultsKey = "note_retry_generation_by_id"
    private static let dismissedWarningBannerGenerationDefaultsKey = "dismissed_warning_banner_generation_by_key"

    // Summary tab notices dismissed per note and notice kind, holding the
    // condition each was dismissed for; a changed condition brings the
    // notice back. The note view is rebuilt per note, so this can't live
    // there (#619).
    @Published private(set) var dismissedSummaryNoticeConditions: [String: String] = AppState.loadDictionary(
        forKey: AppState.dismissedSummaryNoticeConditionsDefaultsKey
    )

    private static let dismissedSummaryNoticeConditionsDefaultsKey = "dismissed_summary_notice_condition_by_key"

    private static func loadDictionary<Value: Codable>(forKey key: String) -> [String: Value] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let values = try? JSONDecoder().decode([String: Value].self, from: data) else {
            return [:]
        }
        return values
    }

    private static func saveDictionary<Value: Codable>(_ values: [String: Value], forKey key: String) {
        guard !values.isEmpty else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(values) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private static func dismissalKey(noteID: UUID, code: QuillUserIssueCode) -> String {
        "\(noteID.uuidString):\(code.rawValue)"
    }

    func noteRetryGeneration(for noteID: UUID) -> Int {
        noteRetryGenerationByID[noteID.uuidString] ?? 0
    }

    @MainActor
    func incrementNoteRetryGeneration(for noteID: UUID) {
        let key = noteID.uuidString
        noteRetryGenerationByID[key] = (noteRetryGenerationByID[key] ?? 0) + 1
        Self.saveDictionary(noteRetryGenerationByID, forKey: Self.noteRetryGenerationDefaultsKey)
        // A retry brings a dismissed warning back on every device, as the
        // generation does here (#745).
        endNoticeDismissals(withPrefix: NoteNoticeDismissals.postProcessingWarningPrefix, noteID: noteID)
        endNoticeDismissals(withPrefix: NoteNoticeDismissals.retranscriptionFailure, noteID: noteID)
    }

    /// The failed-retranscription banner on this note is dismissed on any
    /// device for the note's current status (quill-universal-private#429).
    func isRetranscriptionFailureDismissed(_ item: PipelineHistoryItem) -> Bool {
        noticeDismissalsByNoteID[item.id]?.isDismissed(
            Self.syncedRetranscriptionFailure(status: item.postProcessingStatus)
        ) == true
    }

    /// The failed retranscription as every device dismisses it, for the
    /// status as it syncs (without the provider host), like the warning.
    static func syncedRetranscriptionFailure(status: String) -> NoteNoticeDismissals.Notice {
        .retranscriptionFailure(status: QuillUserIssueRecord.persistedStatusWithoutProviderHost(status))
    }

    /// Dismisses the failed-retranscription banner on every device until the
    /// note's status changes or it is retried. If the store can't save it,
    /// the banner stays, so every device keeps showing the same thing.
    @MainActor
    func dismissRetranscriptionFailure(_ item: PipelineHistoryItem) {
        dismissConditionalNotice(
            Self.syncedRetranscriptionFailure(status: item.postProcessingStatus),
            noteID: item.id,
            fallback: {}
        )
    }

    /// The post-processing warning on this note is dismissed: on any device
    /// for the note's current status (#745), or on this Mac for this retry
    /// generation.
    func isPostProcessingWarningDismissed(_ item: PipelineHistoryItem) -> Bool {
        guard let code = item.userIssueRecord?.code else { return false }
        if noticeDismissalsByNoteID[item.id]?.isDismissed(
            Self.syncedPostProcessingWarning(code: code, status: item.postProcessingStatus)
        ) == true {
            return true
        }
        return isWarningBannerDismissed(noteID: item.id, code: code)
    }

    /// The warning as every device dismisses it. The condition is built from
    /// the status as it syncs, without the provider host, so the iPhone,
    /// which only ever sees that status, computes the same condition, and a
    /// merge that brings the synced status back here doesn't change it.
    static func syncedPostProcessingWarning(code: QuillUserIssueCode, status: String) -> NoteNoticeDismissals.Notice {
        .postProcessingWarning(
            code: code.rawValue,
            status: QuillUserIssueRecord.persistedStatusWithoutProviderHost(status)
        )
    }

    /// Dismisses the post-processing warning on every device until the note's
    /// status changes or it is retried (#745). If the store can't save it,
    /// it stays dismissed on this Mac for this retry generation.
    @MainActor
    func dismissPostProcessingWarning(_ item: PipelineHistoryItem) {
        guard let code = item.userIssueRecord?.code else { return }
        dismissConditionalNotice(
            Self.syncedPostProcessingWarning(code: code, status: item.postProcessingStatus),
            noteID: item.id,
            fallback: { self.dismissWarningBanner(noteID: item.id, code: code) }
        )
    }

    /// Saves a conditional dismissal in the note store so it reaches every
    /// device; `fallback` keeps it on this Mac when the store can't save.
    @MainActor
    private func dismissConditionalNotice(
        _ notice: NoteNoticeDismissals.Notice,
        noteID: UUID,
        fallback: () -> Void
    ) {
        do {
            try pipelineHistoryStore.dismissNotice(notice.key, condition: notice.condition, id: noteID)
            rememberNoticeDismissal(notice, noteID: noteID)
        } catch {
            fallback()
        }
    }

    @MainActor
    private func rememberNoticeDismissal(_ notice: NoteNoticeDismissals.Notice, noteID: UUID) {
        if let updated = (noticeDismissalsByNoteID[noteID] ?? NoteNoticeDismissals())
            .dismissing(notice, at: Date()) {
            noticeDismissalsByNoteID[noteID] = updated
        }
    }

    @MainActor
    private func endNoticeDismissals(withPrefix prefix: String, noteID: UUID) {
        guard (try? pipelineHistoryStore.endNoticeDismissals(withPrefix: prefix, id: noteID)) != nil,
              let updated = noticeDismissalsByNoteID[noteID]?.ending(keysWithPrefix: prefix, at: Date()) else { return }
        noticeDismissalsByNoteID[noteID] = updated
    }

    func isWarningBannerDismissed(noteID: UUID, code: QuillUserIssueCode) -> Bool {
        let key = Self.dismissalKey(noteID: noteID, code: code)
        guard let dismissedGeneration = dismissedWarningBannerGeneration[key] else {
            return false
        }
        return dismissedGeneration == noteRetryGeneration(for: noteID)
    }

    func isNoticeDismissed(noteID: UUID, notice: String) -> Bool {
        dismissedNoticesByNoteID[noteID]?.contains(notice) == true
    }

    /// Dismisses a notice on this note for good, on every device. If the
    /// store can't save it, the banner dismissal for this generation still
    /// keeps it hidden on this Mac.
    @MainActor
    func dismissNotice(noteID: UUID, notice: String, fallbackCode: QuillUserIssueCode? = nil) {
        dismissedNoticesByNoteID[noteID, default: []].insert(notice)
        do {
            try pipelineHistoryStore.dismissNotice(notice, id: noteID)
        } catch {
            if let fallbackCode { dismissWarningBanner(noteID: noteID, code: fallbackCode) }
        }
    }

    @MainActor
    func dismissUnchangedRetranscriptionNotice(noteID: UUID) {
        clearUnchangedRetranscription(noteID: noteID)
    }

    /// Saves the "same transcript" notice for this note so every device
    /// shows it (#742). Like the iPhone, a notice that couldn't be saved
    /// isn't shown: the store is the one place it lives.
    @MainActor
    private func setUnchangedRetranscription(_ marker: NoteUnchangedRetranscription, noteID: UUID) {
        guard (try? pipelineHistoryStore.setUnchangedRetranscription(marker, id: noteID)) != nil else { return }
        unchangedRetranscriptions[noteID] = marker
    }

    /// Ends the "same transcript" notice on every device: dismissed, or a new
    /// retry started, or the transcript edited. The store decides whether
    /// there is one to end, so a marker that just arrived from another
    /// device is ended too. If the store can't save it, the notice stays,
    /// as it does on the other devices.
    @MainActor
    private func clearUnchangedRetranscription(noteID: UUID) {
        guard (try? pipelineHistoryStore.clearUnchangedRetranscription(id: noteID)) != nil else { return }
        unchangedRetranscriptions.removeValue(forKey: noteID)
    }

    @MainActor
    func dismissWarningBanner(noteID: UUID, code: QuillUserIssueCode) {
        let key = Self.dismissalKey(noteID: noteID, code: code)
        dismissedWarningBannerGeneration[key] = noteRetryGeneration(for: noteID)
        Self.saveDictionary(
            dismissedWarningBannerGeneration,
            forKey: Self.dismissedWarningBannerGenerationDefaultsKey
        )
    }

    /// `synced` is the notice as every device dismisses it (#745), or nil
    /// for a notice that stays on this Mac.
    func isSummaryNoticeDismissed(
        noteID: UUID,
        kind: SummaryNoticeKind,
        condition: String,
        synced: NoteNoticeDismissals.Notice? = nil
    ) -> Bool {
        if let synced, noticeDismissalsByNoteID[noteID]?.isDismissed(synced) == true {
            return true
        }
        return dismissedSummaryNoticeConditions["\(noteID.uuidString):\(kind.rawValue)"] == condition
    }

    /// Dismisses a summary notice on every device while `synced` holds
    /// (#745). Notices that don't sync, or a store that can't save, keep
    /// the dismissal on this Mac.
    @MainActor
    func dismissSummaryNotice(
        noteID: UUID,
        kind: SummaryNoticeKind,
        condition: String,
        synced: NoteNoticeDismissals.Notice? = nil
    ) {
        let dismissLocally = {
            self.dismissedSummaryNoticeConditions["\(noteID.uuidString):\(kind.rawValue)"] = condition
            Self.saveDictionary(
                self.dismissedSummaryNoticeConditions,
                forKey: Self.dismissedSummaryNoticeConditionsDefaultsKey
            )
        }
        guard let synced else {
            dismissLocally()
            return
        }
        dismissConditionalNotice(synced, noteID: noteID, fallback: dismissLocally)
    }

    /// A deleted summary takes its notices' dismissals with it, on every
    /// device (#745).
    @MainActor
    func forgetSummaryNoticeDismissals(noteID: UUID) {
        endNoticeDismissals(withPrefix: NoteNoticeDismissals.summaryPrefix, noteID: noteID)
        let prefix = "\(noteID.uuidString):"
        guard dismissedSummaryNoticeConditions.keys.contains(where: { $0.hasPrefix(prefix) }) else { return }
        dismissedSummaryNoticeConditions = dismissedSummaryNoticeConditions.filter { !$0.key.hasPrefix(prefix) }
        Self.saveDictionary(
            dismissedSummaryNoticeConditions,
            forKey: Self.dismissedSummaryNoticeConditionsDefaultsKey
        )
    }

    /// Drops the per-note retry generation and any banner dismissals for a
    /// deleted note so these side-store dictionaries don't grow unbounded.
    @MainActor
    private func forgetWarningBannerState(for noteID: UUID) {
        let dismissalPrefix = "\(noteID.uuidString):"
        let hadState = noteRetryGenerationByID[noteID.uuidString] != nil
            || dismissedWarningBannerGeneration.keys.contains { $0.hasPrefix(dismissalPrefix) }
            || dismissedSummaryNoticeConditions.keys.contains { $0.hasPrefix(dismissalPrefix) }
        guard hadState else { return }
        noteRetryGenerationByID.removeValue(forKey: noteID.uuidString)
        dismissedWarningBannerGeneration = dismissedWarningBannerGeneration.filter {
            !$0.key.hasPrefix(dismissalPrefix)
        }
        dismissedSummaryNoticeConditions = dismissedSummaryNoticeConditions.filter {
            !$0.key.hasPrefix(dismissalPrefix)
        }
        Self.saveDictionary(noteRetryGenerationByID, forKey: Self.noteRetryGenerationDefaultsKey)
        Self.saveDictionary(
            dismissedWarningBannerGeneration,
            forKey: Self.dismissedWarningBannerGenerationDefaultsKey
        )
        Self.saveDictionary(
            dismissedSummaryNoticeConditions,
            forKey: Self.dismissedSummaryNoticeConditionsDefaultsKey
        )
    }

    /// Keeps retry generations and banner dismissals only for listed notes.
    /// Dismissal keys start with the note ID and a colon.
    static func warningBannerState(
        retryGenerations: [String: Int],
        dismissals: [String: Int],
        keepingNoteIDs noteIDs: Set<UUID>
    ) -> (retryGenerations: [String: Int], dismissals: [String: Int]) {
        let listed = Set(noteIDs.map(\.uuidString))
        return (
            retryGenerations.filter { listed.contains($0.key) },
            keepingListedNotes(dismissals, noteIDs: noteIDs)
        )
    }

    /// Keeps entries whose key starts with a listed note's ID and a colon.
    static func keepingListedNotes<Value>(
        _ values: [String: Value],
        noteIDs: Set<UUID>
    ) -> [String: Value] {
        let listed = Set(noteIDs.map(\.uuidString))
        return values.filter { listed.contains(String($0.key.prefix { $0 != ":" })) }
    }

    /// Drops banner state left by notes that no longer exist, for example
    /// when the app was killed while a note was being deleted.
    private func pruneWarningBannerState(keepingNoteIDs noteIDs: Set<UUID>) {
        let pruned = Self.warningBannerState(
            retryGenerations: noteRetryGenerationByID,
            dismissals: dismissedWarningBannerGeneration,
            keepingNoteIDs: noteIDs
        )
        let summaryDismissals = Self.keepingListedNotes(dismissedSummaryNoticeConditions, noteIDs: noteIDs)
        guard pruned.retryGenerations.count != noteRetryGenerationByID.count
            || pruned.dismissals.count != dismissedWarningBannerGeneration.count
            || summaryDismissals.count != dismissedSummaryNoticeConditions.count else { return }
        noteRetryGenerationByID = pruned.retryGenerations
        dismissedWarningBannerGeneration = pruned.dismissals
        dismissedSummaryNoticeConditions = summaryDismissals
        Self.saveDictionary(noteRetryGenerationByID, forKey: Self.noteRetryGenerationDefaultsKey)
        Self.saveDictionary(
            dismissedWarningBannerGeneration,
            forKey: Self.dismissedWarningBannerGenerationDefaultsKey
        )
        Self.saveDictionary(
            dismissedSummaryNoticeConditions,
            forKey: Self.dismissedSummaryNoticeConditionsDefaultsKey
        )
    }

    /// Clears all banner dismissal / retry-generation side state, e.g. when the
    /// entire run history is cleared.
    @MainActor
    private func forgetAllWarningBannerState() {
        guard !noteRetryGenerationByID.isEmpty || !dismissedWarningBannerGeneration.isEmpty
            || !dismissedSummaryNoticeConditions.isEmpty else { return }
        noteRetryGenerationByID = [:]
        dismissedWarningBannerGeneration = [:]
        dismissedSummaryNoticeConditions = [:]
        Self.saveDictionary(noteRetryGenerationByID, forKey: Self.noteRetryGenerationDefaultsKey)
        Self.saveDictionary(
            dismissedWarningBannerGeneration,
            forKey: Self.dismissedWarningBannerGenerationDefaultsKey
        )
        Self.saveDictionary(
            dismissedSummaryNoticeConditions,
            forKey: Self.dismissedSummaryNoticeConditionsDefaultsKey
        )
    }

    /// Also while an audio import saves its file (#753): the import has
    /// already copied the keys and URLs it will send with, so withdrawing
    /// then would still send its audio to that provider.
    var isTranscriptionConfigurationLocked: Bool {
        isRecording || isTranscribing || !retryingItemIDs.isEmpty
            || !pendingAudioImportJobIDs.isEmpty
    }
    @Published private(set) var cloudTranscriptionProgressByHistoryID:
        [UUID: CloudTranscriptionDisplayProgress] = [:]
    /// Notes still marked as cloud-transcribing from an earlier run that no
    /// work is running for: startup didn't resume them (no API key, changed
    /// settings) or the resume failed. The stored status is left as is, so a
    /// later launch can still resume them.
    @Published private(set) var stoppedCloudTranscriptionIDs: Set<UUID> = []
    /// Each running cleanup's chunk progress, for the note's one bar (#697).
    @Published private(set) var postProcessingProgressByNoteID: [UUID: NoteCleanupProgress] = [:]

    /// What cleans up a note's new transcript, for how the one bar is split
    /// (#697). A recording keeps the choice its shortcut made (#347).
    func noteCleanupStage(noteID: UUID) -> NoteCleanupStage {
        let job = activeTranscriptionJobs.values.first { ($0.liveNoteID ?? $0.id) == noteID }
        guard job?.usesPostProcessing ?? !disablePostProcessing else { return .off }
        return postProcessingBackendChoice.isLocal ? .onDevice : .cloud
    }
    // MARK: Note work (#768)

    /// Each note's transcription work, as the Note Browser shows it. The
    /// places below that change a note's work send it what happened
    /// (`NoteWorkEvent`); the shared rules decide what the note shows. The
    /// published sets stay for their other readers.
    @MainActor private(set) lazy var noteWorkBoard = NoteWorkBoard()

    @MainActor
    private func noteWork(_ noteID: UUID) -> NoteWork {
        noteWorkBoard.work(for: noteID.uuidString)
    }

    /// Sends `event` with the note's own cleanup split.
    @MainActor
    private func sendNoteWork(_ event: NoteWorkEvent, noteID: UUID) {
        noteWorkBoard.send(event, for: noteID.uuidString, stage: noteCleanupStage(noteID: noteID))
    }

    /// The cleanup setting, or a job's own choice, changed: every running
    /// work takes its note's split again.
    @MainActor
    private func refreshNoteWorkStages() {
        for key in noteWorkBoard.works.keys {
            guard let noteID = UUID(uuidString: key) else { continue }
            noteWorkBoard.setStage(noteCleanupStage(noteID: noteID), for: key)
        }
    }

    private nonisolated func noteWorkSettingChanged() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { refreshNoteWorkStages() }
        } else {
            Task { @MainActor [weak self] in self?.refreshNoteWorkStages() }
        }
    }

    /// The bar's transcription share for a published chunk count: 0% while
    /// a job still plans, nil when it never reports any.
    static func noteWorkProgress(_ progress: CloudTranscriptionDisplayProgress) -> NoteWorkProgress? {
        if progress == .preparing { return .starting }
        return NoteWorkProgress(completed: progress.completedChunkCount, total: progress.totalChunkCount)
    }

    /// A first cloud transcription with chunks done, none uploading, and
    /// some left: "Resuming cloud transcription…" (#768 rule 2). Every chunk
    /// in, or none done yet, is still transcribing.
    static func isResumingCloudTranscription(_ progress: CloudTranscriptionDisplayProgress) -> Bool {
        if progress.totalChunkCount > 0, progress.completedChunkCount >= progress.totalChunkCount { return false }
        if progress.completedChunkCount == 0, noteWorkProgress(progress) != nil { return false }
        return progress.activeAttempt == nil
    }

    /// A retry (the Note Browser transcribing a note again, or an
    /// audio-only note for the first time) starts, unless the note is being
    /// recovered: "Recovering…" shows first, and the retry starts when it
    /// ends. Work that will report progress starts at 0% (rule 3). A retry
    /// never reads as resuming (rule 1), apart from a first cloud
    /// transcription resumed at launch (`resumesFirstCloudTranscription`).
    @MainActor
    func noteRetryStarted(noteID: UUID) {
        guard noteWork(noteID).transcription != .recovering else { return }
        let rawProgress = cloudTranscriptionProgressByHistoryID[noteID]
        let progress = rawProgress.flatMap(Self.noteWorkProgress)
        if resumesFirstCloudTranscription(noteID: noteID) {
            if let rawProgress, Self.isResumingCloudTranscription(rawProgress) {
                sendNoteWork(.cloudTranscriptionResuming(progress), noteID: noteID)
                // The board takes a resume only on a note without work; any
                // other note still shows its first transcription running.
                if noteWork(noteID).transcription != nil { return }
            }
            sendNoteWork(.transcriptionStarted(.first, reportsProgress: progress != nil), noteID: noteID)
            if let progress { sendNoteWork(.transcriptionProgressed(progress), noteID: noteID) }
            return
        }
        let isAudioOnly = pipelineHistory.first { $0.id == noteID }?.machineStatus == .audioOnly
        sendNoteWork(.transcriptionStarted(isAudioOnly ? .first : .retranscription, reportsProgress: progress != nil), noteID: noteID)
        if let progress { sendNoteWork(.transcriptionProgressed(progress), noteID: noteID) }
    }

    /// A saved first cloud transcription that resumed at launch (the
    /// workflow marks only cloud jobs): the note
    /// is still cloud-transcribing, with no text yet. It reads as a first
    /// transcription, "Resuming cloud transcription…" until its next upload,
    /// as before #886 (#887). A resumed retranscription stays a retry.
    @MainActor
    func resumesFirstCloudTranscription(noteID: UUID) -> Bool {
        guard startupResumeRetryNoteIDs.contains(noteID) else { return false }
        return pipelineHistory.first { $0.id == noteID }?.machineStatus == .cloudTranscribing
    }

    /// The notes `retryingItemIDs` gained and lost since `before`, and the
    /// progress of the ones still retrying.
    @MainActor
    func noteRetriesChanged(from before: Set<UUID>, progressBefore: [UUID: CloudTranscriptionDisplayProgress]) {
        for noteID in retryingItemIDs.subtracting(before) {
            // The note is the retry's now: a native Whisper first
            // transcription still running on it reports late, also after
            // the retry ends (#799).
            nativeWhisperFirstTranscriptionRuns[noteID] = nil
            nativeWhisperFirstTranscriptionPercents[noteID] = nil
            noteRetryStarted(noteID: noteID)
        }
        for noteID in before.subtracting(retryingItemIDs) where noteWork(noteID).transcription != .recovering {
            sendNoteWork(.transcriptionEnded, noteID: noteID)
            // The retry's own cleanup ended inside it, before the retry
            // saved; its work stayed until now (`endPostProcessing`).
            if !postProcessingNoteIDs.contains(noteID) {
                sendNoteWork(.cleanupEnded, noteID: noteID)
            }
        }
        for noteID in retryingItemIDs.intersection(before) {
            let progress = cloudTranscriptionProgressByHistoryID[noteID]
            guard progress != progressBefore[noteID], let progress else { continue }
            let shown = Self.noteWorkProgress(progress)
            if resumesFirstCloudTranscription(noteID: noteID), Self.isResumingCloudTranscription(progress) {
                sendNoteWork(.cloudTranscriptionResuming(shown), noteID: noteID)
                continue
            }
            guard let shown else { continue }
            sendNoteWork(.transcriptionProgressed(shown), noteID: noteID)
        }
    }

    /// A first transcription's chunk progress (rule 2). A retry's progress
    /// goes through `noteRetriesChanged`.
    @MainActor
    func noteFirstTranscriptionProgressed(noteID: UUID, progress: CloudTranscriptionDisplayProgress) {
        guard !retryingItemIDs.contains(noteID) else {
            if resumesFirstCloudTranscription(noteID: noteID), Self.isResumingCloudTranscription(progress) {
                sendNoteWork(.cloudTranscriptionResuming(Self.noteWorkProgress(progress)), noteID: noteID)
            } else if let shown = Self.noteWorkProgress(progress) {
                sendNoteWork(.transcriptionProgressed(shown), noteID: noteID)
            }
            return
        }
        let work = noteWork(noteID)
        // A report that arrives after cleanup took over is late.
        guard work.cleanup == nil else { return }
        let shown = Self.noteWorkProgress(progress)
        let isCloud = pipelineHistory.first { $0.id == noteID }?.machineStatus == .cloudTranscribing
        if isCloud, Self.isResumingCloudTranscription(progress) {
            sendNoteWork(.cloudTranscriptionResuming(shown), noteID: noteID)
            return
        }
        switch work.transcription {
        case .running(.first, _)?, .resumingCloud?:
            break
        case nil:
            // Every chunk in on a note without work is the end of a job
            // whose work already ended; it doesn't start one again.
            if progress.totalChunkCount > 0, progress.completedChunkCount >= progress.totalChunkCount { return }
            sendNoteWork(.transcriptionStarted(.first, reportsProgress: shown != nil), noteID: noteID)
        default:
            return
        }
        if let shown { sendNoteWork(.transcriptionProgressed(shown), noteID: noteID) }
    }

    /// Runs a first transcription (a stopped recording or an import) and,
    /// on native Whisper, shows its percent on the note's bar from the start,
    /// out of 100 like a retry (#798, #799). Native Whisper has no job
    /// store, so the percent goes straight to the note's progress. Other
    /// engines run `body` unchanged.
    func withNativeWhisperFirstTranscriptionProgress<T>(
        noteID: UUID,
        usesNativeWhisper: Bool,
        _ body: () async throws -> T
    ) async throws -> T {
        guard usesNativeWhisper, !Task.isCancelled else { return try await body() }
        let run = UUID()
        let began = await MainActor.run { beginNativeWhisperFirstTranscription(noteID: noteID, run: run) }
        guard began else { return try await body() }
        let report: @Sendable (Int) -> Void = { [weak self] percent in
            Task { @MainActor [weak self] in
                self?.recordNativeWhisperFirstTranscription(percent, noteID: noteID, run: run)
            }
        }
        do {
            let result = try await NativeWhisperProgress.$report.withValue(report) { try await body() }
            await MainActor.run { endNativeWhisperFirstTranscription(noteID: noteID, run: run) }
            return result
        } catch {
            await MainActor.run { endNativeWhisperFirstTranscription(noteID: noteID, run: run) }
            throw error
        }
    }

    /// A job's first transcription still runs on the note: not cancelled,
    /// finished, deleted, or taken over by a retry. Only then does a percent
    /// count, so a late one never brings back a bar that ended.
    @MainActor
    private func isRunningFirstTranscription(noteID: UUID) -> Bool {
        guard !retryingItemIDs.contains(noteID),
              activeTranscriptionJobs.values.contains(where: { Self.noteWorkKey(of: $0) == noteID }),
              pipelineHistory.contains(where: { $0.id == noteID }) else { return false }
        // Only a note showing its first transcription, or no work yet.
        switch noteWork(noteID).transcription {
        case nil, .running(.first, _)?: return true
        default: return false
        }
    }

    @MainActor
    private func beginNativeWhisperFirstTranscription(noteID: UUID, run: UUID) -> Bool {
        guard isRunningFirstTranscription(noteID: noteID) else { return false }
        nativeWhisperFirstTranscriptionRuns[noteID] = run
        nativeWhisperFirstTranscriptionPercents[noteID] = nil
        noteFirstTranscriptionProgressed(noteID: noteID, progress: .preparing)
        return true
    }

    @MainActor
    private func recordNativeWhisperFirstTranscription(_ percent: Int, noteID: UUID, run: UUID) {
        guard nativeWhisperFirstTranscriptionRuns[noteID] == run,
              isRunningFirstTranscription(noteID: noteID) else { return }
        // The bar never moves back within a run.
        if let shown = nativeWhisperFirstTranscriptionPercents[noteID], percent < shown { return }
        nativeWhisperFirstTranscriptionPercents[noteID] = percent
        noteFirstTranscriptionProgressed(
            noteID: noteID,
            progress: CloudTranscriptionDisplayProgress(completedChunkCount: percent, totalChunkCount: 100, activeAttempt: 1)
        )
    }

    /// The transcript is in (or the run failed): any report still on its
    /// way is late. The note's work moves on as before.
    @MainActor
    private func endNativeWhisperFirstTranscription(noteID: UUID, run: UUID) {
        guard nativeWhisperFirstTranscriptionRuns[noteID] == run else { return }
        nativeWhisperFirstTranscriptionRuns[noteID] = nil
        nativeWhisperFirstTranscriptionPercents[noteID] = nil
    }

    /// A first transcription stopped without a job left for the note (a
    /// cloud job resumed at launch, a stopped one). A cleanup carries on.
    @MainActor
    private func noteFirstTranscriptionEnded(noteID: UUID) {
        guard !retryingItemIDs.contains(noteID) else { return }
        switch noteWork(noteID).transcription {
        case .running(.first, _)?, .resumingCloud?:
            sendNoteWork(.transcriptionEnded, noteID: noteID)
        default:
            break
        }
    }

    /// Where a job's first transcription goes when its note changes. A job
    /// that gets its note moves the work to it. A job that lets go of its
    /// note (the note is saved, the dictation was cancelled, or saving
    /// failed) ends that note's first transcription, keeping any cleanup
    /// running there, and starts nothing on its own ID.
    nonisolated static func noteWorkMove(before: UUID, after: UUID, hasLiveNote: Bool) -> (ends: UUID?, starts: UUID?) {
        guard before != after else { return (nil, nil) }
        return (before, hasLiveNote ? after : nil)
    }

    /// The note a transcription job works on, as the toolbar matched it.
    @MainActor
    private static func noteWorkKey(of job: TranscriptionJob) -> UUID {
        job.liveNoteID ?? job.id
    }

    /// A job's first transcription starts on its note, unless the note
    /// already shows work.
    @MainActor
    private func noteTranscriptionJobStarted(noteID: UUID) {
        let work = noteWork(noteID)
        guard work.transcription == nil, work.cleanup == nil else { return }
        sendNoteWork(.transcriptionStarted(.first, reportsProgress: false), noteID: noteID)
    }

    private var transcriptionRetryWorkflowItemIDs: Set<UUID> = []
    private var transcriptionRetryWorkflowProgressIDs: Set<UUID> = []
    /// The running native Whisper first transcription of each note (#799):
    /// a report from an older run is late.
    private var nativeWhisperFirstTranscriptionRuns: [UUID: UUID] = [:]
    /// The percent each run last showed, so its bar never moves back. Not
    /// published: only the note's work draws it.
    private var nativeWhisperFirstTranscriptionPercents: [UUID: Int] = [:]
    /// Retrying notes whose saved job resumed at launch (#887). Set before
    /// `noteRetriesChanged` reads it.
    private(set) var startupResumeRetryNoteIDs: Set<UUID> = []
    @Published var lastTranscript: String = ""
    @Published var errorMessage: String?
    @Published private(set) var historyPersistenceWarning: QuillUserIssueRecord?
    @Published private(set) var isHistoryUnavailable = false
    @Published private(set) var historyArchiveSafety: HistoryArchiveSafety = .normal
    @Published private(set) var isHistoryArchiveTransitioning = false
    @Published private(set) var historyRecoverySnapshots: [HistoryRecoverySnapshotDescriptor] = []
    @Published private(set) var historyRecoveryInspections: [UUID: HistoryRecoveryInspection] = [:]
    @Published private(set) var historyRecoveryInspectionSnapshotID: UUID?
    @Published private(set) var isHistoryRecoveryOperationInProgress = false
    @Published private(set) var historyRecoveryOperationMessage: String?
    @Published private(set) var historyRecoveryImportResult: HistoryRecoveryImportResult?
    var historyUnavailableMessage: String {
        QuillUserIssueRecord(code: .historyPersistenceUnavailable)
            .presentation().compactMessage
    }
    @Published var statusText: String = localizedCatalogString("Ready")

    // MCP interface
    /// The local MCP server runs only after the user allows AI tools in
    /// Settings › AI Tools (#528); everyone starts with it off.
    @Published var isMCPServerEnabled: Bool = UserDefaults.standard.bool(forKey: AppState.mcpServerEnabledStorageKey) {
        didSet {
            UserDefaults.standard.set(isMCPServerEnabled, forKey: Self.mcpServerEnabledStorageKey)
        }
    }
    static let mcpServerEnabledStorageKey = "mcp_server_enabled"
    @Published var mcpServerStatus: MCPServerStatus = .off
    var mcpAdditionalContext: String = ""
    var mcpLastRecordingFailed: Bool = false
    var onTranscriptionCompleted: ((String, String) -> Void)?
    @Published var hasAccessibility = false {
        didSet {
            if !hasAccessibility { pendingEditModeActivation?.cancel() }
        }
    }
    @Published var hotkeyMonitoringErrorMessage: String?
    @Published var isDebugOverlayActive = false
    @Published var selectedSettingsTab: SettingsTab? = .general
    @Published var pipelineHistory: [PipelineHistoryItem] = []
    /// Notes in Recently Deleted, newest deletion first. Their rows and files
    /// stay until Delete Now or 30 days pass.
    @Published private(set) var recentlyDeletedNotes: [PipelineHistoryItem] = []
    /// A note the Note Browser should select and scroll to when it next
    /// shows. The browser clears it after use.
    @Published var noteBrowserOpenRequest: UUID?
    /// The note of the latest recording a person started (shortcut, menu
    /// bar, Note Browser, meeting reminder), set once it has a note. A Note
    /// Browser that is showing opens it even while another note is open; one
    /// opened later starts on the newest note anyway. An MCP start doesn't
    /// set it (#549).
    @Published private(set) var ownRecordingNoteToOpen: UUID?
    @Published private(set) var meetingSummaryGeneratingNoteIDs: Set<UUID> = []
    /// New transcripts from a retry, waiting to be compared (#457).
    @Published private(set) var transcriptionCandidates: [UUID: String] = [:]
    /// Notes whose retry gave the same transcript and was saved without a
    /// comparison, on this Mac or another device (#742), with the transcript
    /// it matched. The Note Browser says so while the note still shows that
    /// transcript, until dismissed or retried on any device.
    @Published private(set) var unchangedRetranscriptions: [UUID: NoteUnchangedRetranscription] = [:]
    /// New summaries waiting to be compared with an edited one (#262).
    @Published private(set) var meetingSummaryCandidates: [UUID: MeetingSummaryCandidate] = [:]
    /// Notes whose summary regeneration gave the same summary, on this Mac
    /// or another device (#745), with the summary it kept. The Summary tab
    /// says so while the note keeps that summary, until dismissed, edited,
    /// or regenerated on any device.
    @Published private(set) var unchangedMeetingSummaries: [UUID: NoteUnchangedSummaryRegeneration] = [:]
    /// What the summary workflow last reported as unchanged, so only a new
    /// one is saved.
    private var workflowUnchangedMeetingSummaries: [UUID: Date] = [:]
    private let meetingSummaryWorkflow: MeetingSummaryWorkflow
    private let transcriptionRetryWorkflow: TranscriptionRetryWorkflow
    private let nativeWhisperWorkflow: NativeWhisperModelWorkflow
    @Published var debugStatusMessage = "Idle"
    @Published var hasScreenRecordingPermission = false
    @MainActor private lazy var permissionGuide = PermissionGuideController()
    @Published var speechRecognitionAuthorizationStatus: SFSpeechRecognizerAuthorizationStatus = .notDetermined
    @Published var launchAtLogin: Bool {
        didSet { setLaunchAtLogin(launchAtLogin) }
    }

    /// Effective recorder route kept in the legacy storage shape for backward
    /// compatibility: a microphone device id or one of the special source ids.
    @Published var selectedMicrophoneID: String {
        didSet {
            UserDefaults.standard.set(selectedMicrophoneID, forKey: selectedMicrophoneStorageKey)
            if AudioInputDevice.isMicrophoneOnly(selectedMicrophoneID) {
                let deviceID = AudioInputDevice.normalizedMicrophoneDeviceID(selectedMicrophoneID)
                if selectedMicrophoneDeviceID != deviceID {
                    selectedMicrophoneDeviceID = deviceID
                }
            }
            scheduleNoteBrowserTranscriptionModeNormalizationForSelectedInput()
        }
    }
    @Published private(set) var selectedMicrophoneDeviceID: String {
        didSet {
            UserDefaults.standard.set(
                selectedMicrophoneDeviceID,
                forKey: selectedMicrophoneDeviceStorageKey
            )
        }
    }
    @Published var availableMicrophones: [AudioDevice] = []
    @Published private(set) var systemDefaultMicrophoneName: String?

    /// Keeps AirPods' microphone ready between recordings (#1000), off by default.
    @Published var keepBluetoothMicReady = UserDefaults.standard.bool(
        forKey: BluetoothMicWarmup.preferenceKey
    ) {
        didSet {
            UserDefaults.standard.set(keepBluetoothMicReady, forKey: BluetoothMicWarmup.preferenceKey)
        }
    }
    @Published private(set) var bluetoothMicStatus: BluetoothMicSession.Status = .inactive
    private let bluetoothMicWarmup = BluetoothMicWarmup(memory: .saved)
    private var bluetoothMicWarmupCancellable: AnyCancellable?
    /// False while setup is open. The recording is still followed then, so
    /// the headset is given back once it ends.
    private let allowsBluetoothMicWarmup = CurrentValueSubject<Bool, Never>(false)

    let audioRecorder = AudioRecorder()
    let systemAudioRecorder = SystemAudioRecorder()
    lazy var systemDefaultAndSystemAudioRecorder = SystemDefaultAndSystemAudioRecorder(
        microphoneRecorder: audioRecorder,
        systemAudioRecorder: systemAudioRecorder
    )
    let hotkeyManager = HotkeyManager()
    let overlayManager = RecordingOverlayManager()
    @MainActor
    private lazy var meetingReminderOverlayManager: MeetingReminderOverlayManager = {
        let manager = MeetingReminderOverlayManager { [weak self] in
            guard let self else {
                return MeetingReminderOverlayContext(
                    phase: .idle,
                    layout: .centerDropdownFill
                )
            }
            let phase: MeetingReminderOverlayContext.Phase =
                if self.isRecording || self.isDebugOverlayActive {
                    // Treat the debug overlay as recording so the reminder shows
                    // its recording (wrapping) variant for visual testing.
                    .recording
                } else if self.isTranscribing {
                    .processing
                } else {
                    .idle
                }
            let layout: MeetingReminderOverlayContext.Layout =
                self.recordingOverlayLayout == .notchSides
                    ? .notchSides
                    : .centerDropdownFill
            return MeetingReminderOverlayContext(
                phase: phase,
                layout: layout
            )
        }
        manager.onVisibleOverlayFrameChange = { [weak self] frame in
            self?.overlayManager.recordingReminderFrameDidChange(frame)
        }
        return manager
    }()
    private var accessibilityTimer: Timer?
    private var audioLevelCancellable: AnyCancellable?
    private var recordingInputHintState: RecordingInputHintState<UUID>?
    private var recordingInputHintInputID: String?
    private var recordingInputHintTimer: DispatchSourceTimer?
    private var recordingInputHintLevelCancellable: AnyCancellable?
    private var recordingInputHintWakeObserver: NSObjectProtocol?
    private var presentedRecordingInputHint: RecordingInputHint?
    private var debugOverlayTimer: Timer?
    private var recordingInitializationTimer: DispatchSourceTimer?
    private var transcribingIndicatorTask: Task<Void, Never>?
    private var liveTranscriber: (any LiveTranscriber)?
    /// Live transcription state that outlives one transcriber, so a mid-recording
    /// input switch can continue on a new transcriber.
    private struct LiveTranscriptionSession {
        let model: TranscriptionModel
        let locale: Locale
        var feed: LiveTranscriptSegmentFeed?
        /// Live-note text of the segments before the current input.
        var displayPrefix = ""
        var finishedSegments: [Task<String?, Never>] = []
        var isRestartPending = false
        /// The input switch whose replacement transcriber may attach.
        var pendingRestartToken: UUID?
        /// Some recorded audio was not live transcribed.
        var isIncomplete = false
    }
    private var liveTranscriptionSession: LiveTranscriptionSession?
    private var currentRecordingLiveNoteID: UUID?
    static let liveTranscriptUpdateInterval: TimeInterval = 0.25
    private var activeRecordingStartedAt: Date?
    private var activeRecordingCalendarSnapshot: RecordingCalendarSnapshot?
    private var activeRecordingTranscriptionEnabled: Bool?

    private var shouldTranscribeActiveRecording: Bool {
        activeRecordingTranscriptionEnabled ?? transcriptionEnabled
    }

    /// The line under "Recording · 03:12" in a recording note: what happens
    /// when the user stops.
    @MainActor
    var activeRecordingNoteHint: String {
        guard shouldTranscribeActiveRecording else {
            return localizedCatalogString("The audio is saved when you finish recording.")
        }
        if liveTranscriptionSession != nil {
            return localizedCatalogString("Text appears here as you speak.")
        }
        return localizedCatalogString("Transcription starts when you finish recording.")
    }

    /// Whether the transcription choice that would actually run right now
    /// (the active recording's choice while recording, otherwise the choice
    /// queued up for the next recording) streams live audio (Apple Live,
    /// API Realtime) and therefore cannot tolerate the combined System
    /// Default + System Audio source.
    @MainActor
    private var currentNoteBrowserTranscriptionChoiceIsLiveOnly: Bool {
        switch currentNoteBrowserTranscriptionChoice {
        case .appleLive, .apiRealtime:
            return true
        case .apiStandard, .nativeWhisper, .legacyMlxWhisper, .localAI:
            return false
        }
    }

    /// Whether the currently active recording is relying on a transcriber
    /// that streams live audio (Apple Live, API Realtime) and therefore
    /// cannot tolerate a mid-recording switch to the combined
    /// System Default + System Audio source.
    @MainActor
    private var isActiveRecordingUsingLiveOnlyTranscription: Bool {
        guard isRecording, shouldTranscribeActiveRecording else { return false }
        return currentNoteBrowserTranscriptionChoiceIsLiveOnly
    }

    /// Whether `inputID` can be selected right now without breaking live
    /// transcription: during an active recording, without breaking the
    /// active recording's live transcriber; otherwise, without queueing up
    /// a source that would immediately force the next recording's live-only
    /// transcription choice to turn off. Used by both the recording
    /// overlay's input switcher and the Note Browser's input picker.
    @MainActor
    func isAudioSourceSelectable(_ source: AudioRecordingSource) -> Bool {
        guard source == .microphoneAndSystemAudio, isRecording else {
            return true
        }
        return !isActiveRecordingUsingLiveOnlyTranscription
    }

    @MainActor
    func isAudioInputSelectable(_ inputID: String) -> Bool {
        isAudioSourceSelectable(AudioRecordingSource(inputID: inputID))
    }

    @MainActor
    var selectedAudioSource: AudioRecordingSource {
        AudioRecordingSource(inputID: activeAudioInputID ?? selectedMicrophoneID)
    }

    @MainActor
    var selectedAudioSourceID: String {
        selectedAudioSource.id
    }

    @MainActor
    func selectAudioSource(_ source: AudioRecordingSource) {
        guard isAudioSourceSelectable(source) else { return }

        let inputID = source == .microphone
            ? selectedMicrophoneDeviceID
            : source.id
        if isRecording {
            switchActiveRecordingInput(to: inputID)
        } else {
            selectedMicrophoneID = inputID
        }
    }

    @MainActor
    func selectAudioSource(withID sourceID: String) {
        selectAudioSource(AudioRecordingSource(inputID: sourceID))
    }

    @MainActor
    func selectMicrophoneDevice(_ deviceID: String) {
        guard !isRecording else { return }
        let normalizedID = AudioInputDevice.normalizedMicrophoneDeviceID(deviceID)
        selectedMicrophoneDeviceID = normalizedID
        if AudioInputDevice.audioSourceID(for: selectedMicrophoneID)
            == AudioInputDevice.defaultMicrophoneID {
            selectedMicrophoneID = normalizedID
        }
    }

    @MainActor
    func selectedMicrophoneDisplayName() -> String {
        if selectedMicrophoneDeviceID == AudioInputDevice.defaultMicrophoneID {
            return systemDefaultMicrophoneDisplayName()
        }
        return availableMicrophones.first(where: {
            $0.uid == selectedMicrophoneDeviceID
        })?.name ?? localizedCatalogString("Selected Microphone")
    }

    @MainActor
    func systemDefaultMicrophoneDisplayName() -> String {
        AudioInputDevice.systemDefaultDisplayName(
            deviceName: systemDefaultMicrophoneName,
            defaultTitle: localizedCatalogString("System Default"),
            format: localizedCatalogString("System Default (%@)")
        )
    }

    @MainActor
    private func currentRecordingAudioSelection() -> RecordingAudioSelection {
        RecordingAudioSelection(
            inputID: selectedMicrophoneID,
            microphoneDeviceID: selectedMicrophoneDeviceID
        )
    }

    @MainActor
    private func accessibleCurrentRecordingAudioSelection(
        startRequestID: UUID,
        onStarted: (@MainActor () -> Void)?
    ) async -> RecordingAudioSelection? {
        while true {
            let selection = currentRecordingAudioSelection()
            guard await ensureRecordingInputAccess(
                for: selection,
                startRequestID: startRequestID,
                onStarted: onStarted
            ) else {
                return nil
            }
            if selection == currentRecordingAudioSelection() {
                return selection
            }
        }
    }

    private var activeAudioInputID: String?
    private var activeInputSwitchToken: UUID?
    private var recordingStartAdmissionLifecycle = RecordingStartLifecycle()
    private var pendingRecordingStartTask: Task<Void, Never>?
    private var physicalAudioStartLifecycle = RecordingStartLifecycle()
    private var isActiveInputSwitchPhysicalStopInProgress = false
    private var overlayTranscriptionID: UUID = UUID()
    private var foregroundTranscriptionJobID: UUID?
    private var activeTranscriptionJobs: [UUID: TranscriptionJob] = [:]
    /// Notes whose transcript is ready and whose post-processing is running, so the
    /// Note Browser can label them apart from notes that are still transcribing.
    @Published private(set) var postProcessingNoteIDs: Set<UUID> = []
    private var postProcessingNoteIDByJobID: [UUID: UUID] = [:]
    /// What stops each running cleanup, for Cancel Post-processing (#699).
    private var postProcessingStopSwitches: [UUID: PostProcessingStopSwitch] = [:]
    private var postProcessingStopSwitchByJobID: [UUID: PostProcessingStopSwitch] = [:]
    @Published private(set) var pendingAudioImportJobIDs: Set<UUID> = []
    let localAIServerManager: LocalAIServerManager
    private let localAIWorkflow: LocalAIModelWorkflow
    @Published private(set) var localAIInstallStates: [String: LocalAIModelInstallViewState] = [:]
    @Published private(set) var contextModelCapabilityWarning: String?
    @Published private var pendingLocalAISelections: [AIProcessingFeature: String] = [:]
    /// Updates of a replaced model still downloading its replacement (#917):
    /// the replacement's ID to the replaced model's. Only an update retires
    /// the old model; downloading the new one on its own leaves it.
    private var localAIReplacementsInProgress: [String: String] = [:]

    @Published var postProcessingBackendChoice: AIProcessingBackendChoice {
        didSet {
            let normalizedChoice = Self.normalizedAIProcessingBackendChoice(
                postProcessingBackendChoice,
                fallbackCloudModelID: postProcessingModel,
                defaultCloudModelID: Self.defaultPostProcessingModel
            )
            if normalizedChoice != postProcessingBackendChoice {
                postProcessingBackendChoice = normalizedChoice
            } else {
                AIProcessingBackendChoiceStore.save(
                    postProcessingBackendChoice,
                    defaults: .standard,
                    key: postProcessingBackendChoiceStorageKey
                )
                if case .cloud(let modelID) = postProcessingBackendChoice,
                   postProcessingModel != modelID {
                    postProcessingModel = modelID
                }
                reconcileFallbackState(for: .postProcessing)
                noteWorkSettingChanged()
            }
        }
    }

    @Published var contextBackendChoice: AIProcessingBackendChoice {
        didSet {
            let normalizedChoice = Self.normalizedAIProcessingBackendChoice(
                contextBackendChoice,
                fallbackCloudModelID: contextModel,
                defaultCloudModelID: Self.defaultContextModel
            )
            if normalizedChoice != contextBackendChoice {
                contextBackendChoice = normalizedChoice
            } else {
                AIProcessingBackendChoiceStore.save(
                    contextBackendChoice,
                    defaults: .standard,
                    key: contextBackendChoiceStorageKey
                )
                if case .cloud(let modelID) = contextBackendChoice,
                   contextModel != modelID {
                    contextModel = modelID
                }
                rebuildContextService()
            }
        }
    }

    @Published var meetingSummaryBackendChoice: AIProcessingBackendChoice {
        didSet {
            let normalizedChoice = Self.normalizedAIProcessingBackendChoice(
                meetingSummaryBackendChoice,
                fallbackCloudModelID: meetingSummaryModel,
                defaultCloudModelID: Self.defaultMeetingSummaryModel
            )
            if normalizedChoice != meetingSummaryBackendChoice {
                meetingSummaryBackendChoice = normalizedChoice
            } else {
                AIProcessingBackendChoiceStore.save(
                    meetingSummaryBackendChoice,
                    defaults: .standard,
                    key: meetingSummaryBackendChoiceStorageKey
                )
                if case .cloud(let modelID) = meetingSummaryBackendChoice,
                   meetingSummaryModel != modelID {
                    meetingSummaryModel = modelID
                }
                reconcileFallbackState(for: .meetingSummary)
            }
        }
    }

    private var contextService: AppContextService
    private var settingsDraftCommits: [UUID: () -> Void] = [:]
    private var contextCaptureTask: Task<AppContext?, Never>?
    private var capturedContext: AppContext?
    /// Changes when context is turned off, so a recording's context resolved
    /// after that is dropped (upstream #341).
    private var contextCaptureGeneration = UUID()
    private var googleCalendarConnectionTask: Task<Void, Never>?
    /// Each account's Google events from its last complete reminder
    /// refresh, reused when only Apple Calendar changed.
    private var googleReminderEventsCaches: [String: GoogleReminderEventsCache] = [:]
    @MainActor
    private lazy var calendarRecordingReminderScheduler = CalendarRecordingReminderScheduler(
        notificationManager: AppNotificationManager.shared,
        inAppPresenter: meetingReminderOverlayManager
    ) { [weak self] timeMin, timeMax, reusesCachedEvents in
        guard let self else { return CalendarReminderEvents(events: []) }
        return try await self.fetchCalendarRecordingReminderEvents(
            timeMin: timeMin,
            timeMax: timeMax,
            reusingGoogleEvents: reusesCachedEvents
        )
    }
    private var isCalendarRecordingReminderSchedulerActive = false
    private var hasShownScreenshotPermissionAlert = false
    private var isEscapeCancelAlertPresented = false
    private var isModelDownloadQuitAlertPresented = false
    private(set) var isModelTerminationCleanupPending = false
    private var shouldTerminateAfterTranscription = false
    private var pendingAudioOnlyStopIDs: Set<UUID> = []
    private var audioDeviceObservers: [NSObjectProtocol] = []
    private var defaultInputDeviceListener: AudioObjectPropertyListenerBlock?
    private var defaultInputDeviceListenerAddress: AudioObjectPropertyAddress?
    private var needsMicrophoneRefreshAfterRecording = false
    private let dependencies: AppStateDependencies
    var storageLayout: AppStateStorageLayout { dependencies.storageLayout }
    var noteAssetStore: NoteAssetStore { NoteAssetStore(storageLayout: storageLayout) }
    var credentialStore: CredentialStore {
        CredentialStore(layout: dependencies.credentialStorageLayout)
    }
    /// API key accounts the Keychain couldn't return at launch.
    private var unreadableAPIKeyAccounts: Set<String> = []
    private let historyWorkflow: HistoryArchiveRecoveryWorkflow
    private var pipelineHistoryStore: PipelineHistoryStore {
        didSet { connectNoteSync(to: pipelineHistoryStore) }
    }
    /// iCloud note sync; created at launch, off until the user turns it on.
    private(set) var noteSyncController: NoteSyncController?
    /// Downloads note audio from iCloud when it is played, retranscribed, or
    /// exported on a Mac that doesn't have it.
    @MainActor lazy var noteAudioDownloader = NoteAudioDownloader(
        downloadsDirectory: storageLayout.noteSyncDirectory.appendingPathComponent("downloads", isDirectory: true),
        fetcher: { [weak self] in self?.noteSyncController?.audioPartFetcher },
        isSyncOn: { [weak self] in self?.noteSyncController?.isEnabled == true },
        // A fetch brings the new marker when another Mac replaced the file,
        // or finds the iCloud data deleted elsewhere.
        onMissingPart: { [weak self] id in self?.noteSyncController?.audioMissing(noteID: id) }
    )
    /// Free space where recordings are kept; tests replace it.
    @MainActor lazy var noteAudioFreeBytes: () -> Int64? = { [root = storageLayout.rootDirectory] in
        NoteAudioDownloadThenDelete.freeBytes(at: root)
    }
    /// Turn Off and Delete from iCloud, after downloading every recording
    /// that is only in iCloud.
    @MainActor private(set) lazy var noteAudioDownloadThenDelete = NoteAudioDownloadThenDelete(work: .init(
        canDownload: { [weak self] in self?.noteSyncController?.isEngineRunning == true },
        recordingsOnlyInICloud: { [weak self] in self?.noteSyncController?.recordingsOnlyInICloud },
        refresh: { [weak self] in
            await self?.noteSyncController?.fetchChangesAndWait(timeLimit: NoteAudioDownloadThenDelete.fetchTimeLimit) ?? false
        },
        confirmWithICloud: { [weak self] in
            await self?.noteSyncController?.checkRecordingsInICloudBeforeDelete() ?? .cannotBeSure
        },
        freeBytes: { [weak self] in self?.noteAudioFreeBytes() },
        download: { [weak self] id in await self?.downloadNoteAudio(noteID: id) == true ? .downloaded : .failed },
        cancelDownload: { [weak self] id in self?.noteAudioDownloader.cancel(noteID: id) },
        deleteFromICloud: { [weak self] in
            await self?.noteSyncController?.turnOff(deleteFromICloud: true) == true ? nil : NoteAudioDeleteFailed()
        },
        turnOff: { [weak self] in await self?.noteSyncController?.turnOff(deleteFromICloud: false) ?? false }
    ))
    /// Speaker labels (#190), kept in their own folder apart from the notes.
    @MainActor private(set) lazy var speakerLabels: SpeakerLabelController = {
        let controller = SpeakerLabelController(
            rootDirectory: storageLayout.speakerLabelsDirectory,
            isSupported: SpeakerLabelRuntime.bundled() != nil
        )
        controller.host = .init(
            transcript: { [weak self] id in self?.pipelineHistory.first { $0.id == id }?.displayedTranscript },
            audio: { [weak self] id in
                guard let self, let item = pipelineHistory.first(where: { $0.id == id }) else { return nil }
                return await downloadNoteAudio(for: item)
            },
            isDownloadingAudio: { [weak self] id in
                self?.noteAudioDownloader.downloadingNotes.contains(id) == true
            },
            cancelAudioDownload: { [weak self] id in self?.noteAudioDownloader.cancel(noteID: id) },
            languageCode: { [weak self] id in
                guard let item = self?.pipelineHistory.first(where: { $0.id == id }) else { return nil }
                return item.spokenLanguage?.languageCode ?? item.transcriptionLanguageCode
            },
            holdAudio: { [weak self] id, isHeld in self?.noteAudioExportChanged(id, isRunning: isHeld) },
            changed: { [weak self] id in self?.sendSpeakers(of: [id]) }
        )
        return controller
    }()
    /// The speakers a summary waiting to be chosen was made with.
    @MainActor private var candidateSummarySpeakers: [UUID: [String]] = [:]
    private var recordingJournalStore: RecordingJournalStore
    private var cloudTranscriptionJobStore: CloudTranscriptionJobStore
    @MainActor private let cloudTranscriptionHistoryCoordinator =
        CloudTranscriptionHistoryCoordinator()
    private var activeSegmentedJournalController: SegmentedRecordingJournalController?
    private var activeRecordingStorageFailureID: UUID?
    private let recordingJournalFinalizationQueue = DispatchQueue(
        label: "com.woosublee.quill.recording-journal.finalization",
        qos: .userInitiated
    )
    /// Recover Again rebuilds audio on its own queue, so a long rebuild
    /// never holds up finishing a new recording or removing deleted pieces.
    private let recordingRecoveryAgainQueue = DispatchQueue(
        label: "com.woosublee.quill.recording-journal.recover-again",
        qos: .userInitiated
    )
    private var pendingRecordingJournalFinalizationCount = 0
    /// Background removals of unrecovered recordings' pieces; quitting waits
    /// for them briefly so a deleted note does not come back on next launch.
    private let recordingPieceRemovalGroup = DispatchGroup()
    private var pendingRecordingStartCount = 0
    private var activeRecordingID: UUID?
    private let shortcutSessionController = DictationShortcutSessionController()
    private var activeRecordingTriggerMode: RecordingTriggerMode?
    /// Original-field insertion (upstream #340): the field focused when the
    /// recording started, whether that recording uses it, and the current
    /// attempt. A newer start clears `textInsertionTargetID`, so an earlier
    /// dictation's insertion steps no longer act.
    private var activeTextInsertionTarget: AppTextInsertionTarget?
    private var activeOriginalFieldInsertionEnabled = false
    private var textInsertionTargetID: UUID?
    private var textInsertionPlans: [UUID: TextInsertionPlan] = [:]
    /// How the current recording was started (#556, #557). Set by every
    /// start, so a recording started inside the app never reads the front
    /// app's selection.
    private var activeRecordingStartSource: RecordingStartSource = .inApp
    /// Transcription jobs from recordings started inside the app: they end
    /// in their note, never at the cursor or on the clipboard (#557).
    private var inAppRecordingJobIDs: Set<UUID> = []
    private var insertionAccessibilityCancellable: AnyCancellable?
    /// The request to the app in front to expose its selection to Edit Mode.
    private var pendingEditModeActivation: LazyAccessibilityRequest?
    private let insertionAccessibilityQueue = DispatchQueue(label: "Quill.insertion-accessibility", qos: .utility)
    private var currentSessionIntent: SessionIntent = .dictation
    private var pendingSelectionSnapshot: AppSelectionSnapshot?
    private var pendingSelectionSnapshotTask: Task<AppSelectionSnapshot, Never>?
    private var pendingManualCommandInvocation = false
    private var pendingShortcutStartTask: Task<Void, Never>?
    private var doubleTapTimeoutWorkItem: DispatchWorkItem?
    private var pendingShortcutStartMode: RecordingTriggerMode?
    private var realtimeService: RealtimeTranscriptionService?
    private var realtimeLanguageConfiguration: RealtimeTranscriptionLanguageConfiguration?
    private var criticalDictationActivityState = CriticalDictationActivityState()
    private var activeAudioInterruption: ActiveAudioInterruption?
    private var pendingOverlayDismissToken: UUID?
    private var shouldMonitorHotkeys = false
    private var isApplyingNoteBrowserTranscriptionChoice = false
    private var isCapturingShortcut = false
    private var isAwaitingMicrophonePermission = false
    private var isAwaitingSpeechRecognitionPermission = false
    private var pendingMicrophonePermissionContext: PendingRecordingPermissionContext?
    private var pendingSpeechPermissionContext: PendingRecordingPermissionContext?

    init(dependencies: AppStateDependencies = .live) {
        self.dependencies = dependencies
        let nativeWhisperWorkflow = NativeWhisperModelWorkflow(
            dependencies: dependencies.nativeWhisper
        )
        self.nativeWhisperWorkflow = nativeWhisperWorkflow
        nativeWhisperInstallStatus = nativeWhisperWorkflow.initialState.installStatus
        nativeWhisperInstallProgress = nativeWhisperWorkflow.initialState.installProgress
        let storageLayout = dependencies.storageLayout
        let historyWorkflow = HistoryArchiveRecoveryWorkflow(
            storageLayout: storageLayout,
            makeHistoryStore: dependencies.makePipelineHistoryStore
        )
        let meetingSummaryWorkflow = MeetingSummaryWorkflow(
            dependencies: MeetingSummaryWorkflowDependencies(
                makeGenerator: dependencies.makeMeetingSummaryGenerator,
                now: { Date() }
            )
        )
        let transcriptionRetryWorkflow = TranscriptionRetryWorkflow()
        let historyStartup = historyWorkflow.prepareStartup()
        self.historyWorkflow = historyWorkflow
        self.meetingSummaryWorkflow = meetingSummaryWorkflow
        self.transcriptionRetryWorkflow = transcriptionRetryWorkflow
        pipelineHistoryStore = historyStartup.activeStore
        let audioDirectory = storageLayout.audioDirectory
        recordingJournalStore = RecordingJournalStore(
            audioDirectory: audioDirectory
        )
        cloudTranscriptionJobStore = CloudTranscriptionJobStore(
            jobsDirectory: storageLayout.cloudTranscriptionJobsDirectory,
            temporaryRoot: storageLayout.cloudTranscriptionTemporaryDirectory
        )
        UserDefaults.standard.removeObject(forKey: "force_http2_transcription")
        Self.migrateModelStorageKeys()
        let hasCompletedSetup = UserDefaults.standard.bool(forKey: "hasCompletedSetup")
        Self.seedFirstInstallDefaultsIfNeeded(
            defaults: .standard,
            hasCompletedSetup: hasCompletedSetup
        )
        let hasStoredTranscriptionEnabled = UserDefaults.standard.object(
            forKey: transcriptionEnabledStorageKey
        ) != nil
        let transcriptionEnabled = hasStoredTranscriptionEnabled
            ? UserDefaults.standard.bool(forKey: transcriptionEnabledStorageKey)
            : true
        if hasCompletedSetup && !hasStoredTranscriptionEnabled {
            UserDefaults.standard.set(true, forKey: transcriptionEnabledStorageKey)
        }
        let initialCredentialStore = CredentialStore(
            layout: dependencies.credentialStorageLayout
        )
        let apiKeyLoad = initialCredentialStore.loadReportingFailure(account: apiKeyStorageKey)
        let apiKey = Self.storedAPIKey(apiKeyLoad)
        let apiBaseURL = Self.loadStoredAPIBaseURL(
            account: "api_base_url",
            credentialStore: initialCredentialStore
        )
        // Dropped models move once, on the first launch with this list, and
        // only if that launch is on Groq; Groq still serves them, so one
        // chosen afterwards, on any provider, stays (#577).
        let migratesDroppedGroqModels = !UserDefaults.standard.bool(
            forKey: droppedGroqModelsMigratedStorageKey
        )
        for key in [
            postProcessingModelStorageKey,
            postProcessingFallbackModelStorageKey,
            contextModelStorageKey,
            meetingSummaryModelStorageKey,
            meetingSummaryFallbackModelStorageKey
        ] {
            ModelConfiguration.migrateGroqSelection(
                key: key,
                baseURL: apiBaseURL,
                defaults: .standard,
                includingDroppedModels: migratesDroppedGroqModels
            )
        }
        // A `.cloud` fallback choice is encoded like a backend choice, so
        // the same migration moves it off a retired Groq model.
        for key in [
            postProcessingBackendChoiceStorageKey,
            contextBackendChoiceStorageKey,
            meetingSummaryBackendChoiceStorageKey,
            postProcessingFallbackChoiceStorageKey,
            meetingSummaryFallbackChoiceStorageKey
        ] {
            AIProcessingBackendChoiceStore.migrateGroqSelection(
                key: key,
                baseURL: apiBaseURL,
                defaults: .standard,
                includingDroppedModels: migratesDroppedGroqModels
            )
        }
        if migratesDroppedGroqModels {
            UserDefaults.standard.set(true, forKey: droppedGroqModelsMigratedStorageKey)
        }
        let transcriptionModel = UserDefaults.standard.string(forKey: transcriptionModelStorageKey) ?? Self.defaultTranscriptionModel
        let transcriptionAPIURL = Self.loadOptionalStoredAPIValue(
            account: transcriptionAPIURLStorageKey,
            credentialStore: initialCredentialStore
        )
        let transcriptionAPIKeyLoad = initialCredentialStore.loadReportingFailure(
            account: transcriptionAPIKeyStorageKey
        )
        let transcriptionAPIKey = Self.storedAPIKey(transcriptionAPIKeyLoad)
        let meetingSummarySettingsInitialized = UserDefaults.standard.bool(
            forKey: meetingSummarySettingsInitializedStorageKey
        )
        let rememberedPostProcessingModel = Self.normalizedCloudModelID(
            UserDefaults.standard.string(forKey: postProcessingModelStorageKey) ?? "",
            defaultModelID: Self.defaultPostProcessingModel
        )
        let rememberedContextModel = Self.normalizedCloudModelID(
            Self.loadStoredContextModel(key: contextModelStorageKey),
            defaultModelID: Self.defaultContextModel
        )
        let postProcessingBackendChoice = Self.normalizedAIProcessingBackendChoice(
            AIProcessingBackendChoiceStore.load(
                defaults: .standard,
                key: postProcessingBackendChoiceStorageKey,
                fallbackCloudModelID: rememberedPostProcessingModel
            ),
            fallbackCloudModelID: rememberedPostProcessingModel,
            defaultCloudModelID: Self.defaultPostProcessingModel
        )
        let contextBackendChoice = Self.normalizedAIProcessingBackendChoice(
            AIProcessingBackendChoiceStore.load(
                defaults: .standard,
                key: contextBackendChoiceStorageKey,
                fallbackCloudModelID: rememberedContextModel
            ),
            fallbackCloudModelID: rememberedContextModel,
            defaultCloudModelID: Self.defaultContextModel
        )
        let postProcessingModel = switch postProcessingBackendChoice {
        case .cloud(let modelID): modelID
        case .localAI: rememberedPostProcessingModel
        }
        let contextModel = switch contextBackendChoice {
        case .cloud(let modelID): modelID
        case .localAI: rememberedContextModel
        }
        let postProcessingFallback = Self.loadFallbackChoice(
            key: postProcessingFallbackChoiceStorageKey,
            userSelectedKey: postProcessingFallbackChoiceUserSelectedStorageKey,
            cloudConsentKey: postProcessingFallbackCloudConsentStorageKey,
            legacyModelKey: postProcessingFallbackModelStorageKey,
            primary: postProcessingBackendChoice,
            apiBaseURL: apiBaseURL,
            defaultCloudModelID: Self.defaultPostProcessingFallbackModel
        )
        let rememberedMeetingSummaryModel: String
        let meetingSummaryFallback: AIProcessingFallbackChoiceStore.Loaded
        let meetingSummaryBackendChoice: AIProcessingBackendChoice
        if meetingSummarySettingsInitialized {
            rememberedMeetingSummaryModel = Self.normalizedCloudModelID(
                UserDefaults.standard.string(
                    forKey: meetingSummaryModelStorageKey
                ) ?? "",
                defaultModelID: Self.defaultMeetingSummaryModel
            )
            meetingSummaryBackendChoice = Self.normalizedAIProcessingBackendChoice(
                AIProcessingBackendChoiceStore.load(
                    defaults: .standard,
                    key: meetingSummaryBackendChoiceStorageKey,
                    fallbackCloudModelID: rememberedMeetingSummaryModel
                ),
                fallbackCloudModelID: rememberedMeetingSummaryModel,
                defaultCloudModelID: Self.defaultMeetingSummaryModel
            )
            meetingSummaryFallback = Self.loadFallbackChoice(
                key: meetingSummaryFallbackChoiceStorageKey,
                userSelectedKey: meetingSummaryFallbackChoiceUserSelectedStorageKey,
                cloudConsentKey: meetingSummaryFallbackCloudConsentStorageKey,
                legacyModelKey: meetingSummaryFallbackModelStorageKey,
                primary: meetingSummaryBackendChoice,
                apiBaseURL: apiBaseURL,
                defaultCloudModelID: Self.defaultMeetingSummaryFallbackModel
            )
        } else {
            rememberedMeetingSummaryModel = postProcessingModel
            // Consent given for post-processing doesn't carry over: a cloud
            // fallback on a local summary primary becomes None.
            meetingSummaryFallback = AIProcessingFallbackState(
                choice: postProcessingFallback.choice,
                isUserSelected: postProcessingFallback.isUserSelected
            ).reconciled(
                primary: postProcessingBackendChoice,
                apiBaseURL: apiBaseURL,
                defaultCloudModelID: Self.defaultMeetingSummaryFallbackModel
            )
            meetingSummaryBackendChoice = postProcessingBackendChoice
        }
        let meetingSummaryModel = switch meetingSummaryBackendChoice {
        case .cloud(let modelID): modelID
        case .localAI: rememberedMeetingSummaryModel
        }
        let outputLanguage = UserDefaults.standard.string(
            forKey: outputLanguageStorageKey
        ) ?? ""
        let meetingSummaryOutputLanguage = meetingSummarySettingsInitialized
            ? UserDefaults.standard.string(
                forKey: meetingSummaryOutputLanguageStorageKey
            ) ?? ""
            : outputLanguage

        UserDefaults.standard.set(
            postProcessingModel,
            forKey: postProcessingModelStorageKey
        )
        UserDefaults.standard.set(contextModel, forKey: contextModelStorageKey)
        UserDefaults.standard.set(
            meetingSummaryModel,
            forKey: meetingSummaryModelStorageKey
        )
        AIProcessingFallbackChoiceStore.save(
            postProcessingFallback,
            defaults: .standard,
            key: postProcessingFallbackChoiceStorageKey,
            userSelectedKey: postProcessingFallbackChoiceUserSelectedStorageKey,
            cloudConsentKey: postProcessingFallbackCloudConsentStorageKey
        )
        AIProcessingFallbackChoiceStore.save(
            meetingSummaryFallback,
            defaults: .standard,
            key: meetingSummaryFallbackChoiceStorageKey,
            userSelectedKey: meetingSummaryFallbackChoiceUserSelectedStorageKey,
            cloudConsentKey: meetingSummaryFallbackCloudConsentStorageKey
        )
        UserDefaults.standard.set(
            meetingSummaryOutputLanguage,
            forKey: meetingSummaryOutputLanguageStorageKey
        )
        AIProcessingBackendChoiceStore.save(
            postProcessingBackendChoice,
            defaults: .standard,
            key: postProcessingBackendChoiceStorageKey
        )
        AIProcessingBackendChoiceStore.save(
            contextBackendChoice,
            defaults: .standard,
            key: contextBackendChoiceStorageKey
        )
        AIProcessingBackendChoiceStore.save(
            meetingSummaryBackendChoice,
            defaults: .standard,
            key: meetingSummaryBackendChoiceStorageKey
        )
        let localAIServerManager = dependencies.localAI.makeServerManager()
        let shortcuts = Self.loadShortcutConfiguration(
            holdKey: holdShortcutStorageKey,
            toggleKey: toggleShortcutStorageKey,
            copyAgainKey: copyAgainShortcutStorageKey
        )
        let savedHoldCustomShortcut = Self.loadSavedCustomShortcut(
            forKey: savedHoldCustomShortcutStorageKey,
            fallback: shortcuts.hold.isCustom ? shortcuts.hold : nil
        )
        let savedToggleCustomShortcut = Self.loadSavedCustomShortcut(
            forKey: savedToggleCustomShortcutStorageKey,
            fallback: shortcuts.toggle.isCustom ? shortcuts.toggle : nil
        )
        let savedCopyAgainCustomShortcut = Self.loadSavedCustomShortcut(
            forKey: savedCopyAgainCustomShortcutStorageKey,
            fallback: shortcuts.copyAgain.isCustom ? shortcuts.copyAgain : nil
        )
        let storedRecordingCancelShortcut = Self.loadShortcut(forKey: recordingCancelShortcutStorageKey)
        let recordingCancelShortcut = Self.initialRecordingCancelShortcut(
            stored: storedRecordingCancelShortcut.binding,
            hold: shortcuts.hold,
            toggle: shortcuts.toggle
        )
        let savedRecordingCancelCustomShortcut = Self.loadSavedCustomShortcut(
            forKey: savedRecordingCancelCustomShortcutStorageKey,
            fallback: recordingCancelShortcut.isCustom && recordingCancelShortcut != .defaultRecordingCancel
                ? recordingCancelShortcut
                : nil
        )
        let customVocabulary = UserDefaults.standard.string(forKey: customVocabularyStorageKey) ?? ""
        let customSystemPrompt = UserDefaults.standard.string(forKey: customSystemPromptStorageKey) ?? ""
        let customContextPrompt = UserDefaults.standard.string(forKey: customContextPromptStorageKey) ?? ""
        let instructionExecutionGuardEnabled = UserDefaults.standard.object(
            forKey: instructionExecutionGuardEnabledStorageKey
        ) == nil
            ? true
            : UserDefaults.standard.bool(forKey: instructionExecutionGuardEnabledStorageKey)
        let customSystemPromptLastModified = UserDefaults.standard.string(forKey: customSystemPromptLastModifiedStorageKey) ?? ""
        let customContextPromptLastModified = UserDefaults.standard.string(forKey: customContextPromptLastModifiedStorageKey) ?? ""
        let storedContextScreenshotMaxDimension = UserDefaults.standard.object(forKey: contextScreenshotMaxDimensionStorageKey) != nil
            ? UserDefaults.standard.integer(forKey: contextScreenshotMaxDimensionStorageKey)
            : Self.defaultContextScreenshotMaxDimension
        let contextScreenshotMaxDimension = Self.normalizedContextScreenshotMaxDimension(storedContextScreenshotMaxDimension)
        let desktopScreenshotFallbackEnabled = DesktopScreenshotFallbackPreference.load(from: .standard)
        let shortcutStartDelay = max(0, UserDefaults.standard.double(forKey: shortcutStartDelayStorageKey))
        let isCommandModeEnabled = UserDefaults.standard.object(forKey: commandModeEnabledStorageKey) == nil
            ? false
            : UserDefaults.standard.bool(forKey: commandModeEnabledStorageKey)
        let commandModeStyle = CommandModeStyle(
            rawValue: UserDefaults.standard.string(forKey: commandModeStyleStorageKey) ?? ""
        ) ?? .automatic
        let commandModeManualModifier = CommandModeManualModifier(
            rawValue: UserDefaults.standard.string(forKey: commandModeManualModifierStorageKey) ?? ""
        ) ?? .option
        let preserveClipboard = UserDefaults.standard.object(forKey: preserveClipboardStorageKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: preserveClipboardStorageKey)
        let keepDictationInClipboardHistory = UserDefaults.standard.bool(forKey: keepDictationInClipboardHistoryStorageKey)
        let realtimeStreamingEnabled = UserDefaults.standard.bool(forKey: realtimeStreamingEnabledStorageKey)
        let realtimeStreamingModel = UserDefaults.standard.string(forKey: realtimeStreamingModelStorageKey) ?? ""
        let showRealtimeTranscriptionOption = UserDefaults.standard.bool(
            forKey: showRealtimeTranscriptionOptionStorageKey
        )
        let dictationAudioInterruptionEnabled = UserDefaults.standard.bool(
            forKey: dictationAudioInterruptionEnabledStorageKey
        )
        let recordingOverlayLayout = RecordingOverlayLayout.find(
            rawValue: UserDefaults.standard.string(forKey: recordingOverlayLayoutStorageKey)
        )
        let overlayWaveformDisplayMode = OverlayWaveformDisplayMode.find(
            rawValue: UserDefaults.standard.string(forKey: overlayWaveformDisplayModeStorageKey)
        )
        let storedGoogleCalendarAccounts = GoogleCalendarAccountMigration.run(defaults: .standard)
        let calendarRecordingRemindersEnabled = UserDefaults.standard.bool(forKey: calendarRecordingRemindersEnabledStorageKey)
        let calendarRecordingReminderLeadMinutes: [Int]
        if let storedCalendarRecordingReminderLeadMinuteList = UserDefaults.standard.array(
            forKey: calendarRecordingReminderLeadMinutesListStorageKey
        ) as? [Int] {
            calendarRecordingReminderLeadMinutes = CalendarRecordingReminderScheduler.normalizedLeadMinutes(
                storedCalendarRecordingReminderLeadMinuteList
            )
            if calendarRecordingReminderLeadMinutes != storedCalendarRecordingReminderLeadMinuteList {
                UserDefaults.standard.set(
                    calendarRecordingReminderLeadMinutes,
                    forKey: calendarRecordingReminderLeadMinutesListStorageKey
                )
            }
        } else {
            let storedCalendarRecordingReminderLeadMinutes = UserDefaults.standard.object(
                forKey: legacyCalendarRecordingReminderLeadMinutesStorageKey
            ) != nil
                ? UserDefaults.standard.integer(forKey: legacyCalendarRecordingReminderLeadMinutesStorageKey)
                : CalendarRecordingReminderScheduler.defaultLeadMinutes
            calendarRecordingReminderLeadMinutes = CalendarRecordingReminderScheduler.normalizedLeadMinutes([
                storedCalendarRecordingReminderLeadMinutes
            ])
            UserDefaults.standard.set(
                calendarRecordingReminderLeadMinutes,
                forKey: calendarRecordingReminderLeadMinutesListStorageKey
            )
        }
        let storedCalendarRecordingReminderRefreshIntervalMinutes = UserDefaults.standard.object(forKey: calendarRecordingReminderRefreshIntervalMinutesStorageKey) != nil
            ? UserDefaults.standard.integer(forKey: calendarRecordingReminderRefreshIntervalMinutesStorageKey)
            : CalendarRecordingReminderScheduler.defaultRefreshIntervalMinutes
        let calendarRecordingReminderRefreshIntervalMinutes = CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(storedCalendarRecordingReminderRefreshIntervalMinutes)
        let isPressEnterVoiceCommandEnabled = UserDefaults.standard.object(forKey: pressEnterVoiceCommandStorageKey) == nil
            ? true
            : UserDefaults.standard.bool(forKey: pressEnterVoiceCommandStorageKey)
        let useLocalTranscription = UserDefaults.standard.bool(forKey: useLocalTranscriptionStorageKey)
        let localWhisperPath = UserDefaults.standard.string(forKey: localWhisperPathStorageKey) ?? ""
        let useLegacyMlxWhisper = UserDefaults.standard.bool(forKey: useLegacyMlxWhisperStorageKey)
        let hasStoredLegacyMlxWhisperOptionsVisibility = UserDefaults.standard.object(forKey: showLegacyMlxWhisperOptionsStorageKey) != nil
        let showLegacyMlxWhisperOptions = hasStoredLegacyMlxWhisperOptionsVisibility
            ? UserDefaults.standard.bool(forKey: showLegacyMlxWhisperOptionsStorageKey)
            : useLegacyMlxWhisper
        if !hasStoredLegacyMlxWhisperOptionsVisibility {
            UserDefaults.standard.set(showLegacyMlxWhisperOptions, forKey: showLegacyMlxWhisperOptionsStorageKey)
        }
        let disableContextCapture = UserDefaults.standard.bool(forKey: disableContextCaptureStorageKey)
        let disableAutoPaste = UserDefaults.standard.bool(forKey: disableAutoPasteStorageKey)
        let disablePostProcessing = UserDefaults.standard.bool(forKey: disablePostProcessingStorageKey)
        let disableMeetingSummary = meetingSummarySettingsInitialized
            ? UserDefaults.standard.bool(forKey: disableMeetingSummaryStorageKey)
            : true
        // The note browser is always on now (#518). An old opt-out is turned
        // on once, so an older build after a downgrade keeps it on too.
        if UserDefaults.standard.object(forKey: Self.retiredNoteBrowserEnabledStorageKey) as? Bool == false {
            UserDefaults.standard.set(true, forKey: Self.retiredNoteBrowserEnabledStorageKey)
        }
        let transcriptionLanguage = TranscriptionLanguage.find(
            code: UserDefaults.standard.string(forKey: transcriptionLanguageStorageKey) ?? "ko"
        )
        let localTranscriptionModel = TranscriptionModel.find(
            id: UserDefaults.standard.string(forKey: localTranscriptionModelStorageKey) ?? TranscriptionModel.default.id
        )
        let soundVolume: Float = UserDefaults.standard.object(forKey: soundVolumeStorageKey) != nil
            ? UserDefaults.standard.float(forKey: soundVolumeStorageKey) : 1.0
        let alertSoundsEnabled = UserDefaults.standard.object(forKey: alertSoundsEnabledStorageKey) != nil
            ? UserDefaults.standard.bool(forKey: alertSoundsEnabledStorageKey)
            : soundVolume > 0
        
        let initialMacros: [VoiceMacro]
        if let data = UserDefaults.standard.data(forKey: "voice_macros"),
           let decoded = try? JSONDecoder().decode([VoiceMacro].self, from: data) {
            initialMacros = decoded
        } else {
            initialMacros = []
        }

        let initialAccessibility = AXIsProcessTrusted()
        let initialScreenCapturePermission = CGPreflightScreenCaptureAccess()
        var savedHistory: [PipelineHistoryItem] = []
        var cloudReconciliation: CloudTranscriptionReconciliation?

        if historyStartup.permitsNormalHistoryStartup {
            Self.recoverRecordingJournalsBeforeHistoryLoad(
                recordingJournalStore: recordingJournalStore,
                historyStore: pipelineHistoryStore,
                storageLayout: storageLayout
            )
            let transcriptDirectory = storageLayout.transcriptDirectory
            savedHistory = pipelineHistoryStore.loadAllHistory()
            if pipelineHistoryStore.availability == .ready {
                var referenceTrust = pipelineHistoryStore.referenceTrust
                var shouldBootstrapAssetReferenceSnapshot = false
                let loadedAudioFileNames = Set(savedHistory.compactMap(\.audioFileName))
                let loadedTranscriptFileNames = Set(savedHistory.compactMap(\.transcriptFileName))
                if !pipelineHistoryStore.hadPersistentStoreAtLoad,
                   Self.hasStoredAssets(
                       audioDirectory: audioDirectory,
                       transcriptDirectory: transcriptDirectory
                   ) {
                    Self.markAssetReferencesIncomplete(
                        storageRoot: audioDirectory.deletingLastPathComponent()
                    )
                    referenceTrust = .recovered
                } else {
                    switch pipelineHistoryStore.assetReferenceSnapshotState(
                        audioFileNames: loadedAudioFileNames,
                        transcriptFileNames: loadedTranscriptFileNames
                    ) {
                    case .matches:
                        break
                    case .missing:
                        if Self.hasUnreferencedStoredAssets(
                            audioDirectory: audioDirectory,
                            transcriptDirectory: transcriptDirectory,
                            referencedAudioFileNames: loadedAudioFileNames,
                            referencedTranscriptFileNames: loadedTranscriptFileNames
                        ) {
                            Self.markAssetReferencesIncomplete(
                                storageRoot: audioDirectory.deletingLastPathComponent()
                            )
                            referenceTrust = .recovered
                        } else {
                            shouldBootstrapAssetReferenceSnapshot = true
                            referenceTrust = .unavailable
                        }
                    case .mismatch, .unavailable:
                        Self.markAssetReferencesIncomplete(
                            storageRoot: audioDirectory.deletingLastPathComponent()
                        )
                        referenceTrust = .recovered
                    }
                }
                let startupNoteAssetStore = NoteAssetStore(
                    storageLayout: storageLayout
                )
                if referenceTrust.permitsStartupReferenceCleanup {
                    var removedStoredFiles: [DeletedPipelineHistoryAssets] = []
                    do {
                        removedStoredFiles = try pipelineHistoryStore.trim(to: maxPipelineHistoryCount)
                    } catch {
                        print("Failed to trim pipeline history during init: \(error)")
                    }
                    let survivingHistory = removedStoredFiles.isEmpty
                        ? savedHistory
                        : pipelineHistoryStore.loadAllHistory()
                    let canDeleteTrimmedAssets =
                        pipelineHistoryStore.availability == .ready
                        && pipelineHistoryStore.referenceTrust
                            .permitsStartupReferenceCleanup
                    let deletableAssets = canDeleteTrimmedAssets
                        ? Self.deletableAssets(
                            removed: removedStoredFiles,
                            survivingHistory: survivingHistory
                        )
                        : []
                    let deletableAudioFileNames = Set(
                        deletableAssets.compactMap(\.audioFileName)
                    )
                    let deletableTranscriptFileNames = Set(
                        deletableAssets.compactMap(\.transcriptFileName)
                    )
                    var deletedAudioFileNames = Set<String>()
                    var deletedTranscriptFileNames = Set<String>()
                    for removedAssets in removedStoredFiles {
                        cloudTranscriptionJobStore.invalidateSession(
                            historyID: removedAssets.historyID
                        )
                        let audioFileName = removedAssets.audioFileName.flatMap {
                            deletableAudioFileNames.contains($0)
                                && deletedAudioFileNames.insert($0).inserted
                                ? $0
                                : nil
                        }
                        let transcriptFileName =
                            removedAssets.transcriptFileName.flatMap {
                                deletableTranscriptFileNames.contains($0)
                                    && deletedTranscriptFileNames.insert($0).inserted
                                    ? $0
                                    : nil
                            }
                        try? startupNoteAssetStore.deleteAssets(
                            audioFileName: audioFileName,
                            transcriptFileName: transcriptFileName
                        )
                        try? cloudTranscriptionJobStore.delete(
                            historyID: removedAssets.historyID,
                            session: nil
                        )
                    }
                    if !removedStoredFiles.isEmpty {
                        savedHistory = survivingHistory
                        referenceTrust = pipelineHistoryStore.referenceTrust
                    }
                } else {
                    print("Skipping startup history cleanup because asset references are unavailable.")
                }
                savedHistory = Self.markInterruptedRecoveryPlaceholders(
                    in: savedHistory,
                    store: pipelineHistoryStore
                )
                try? cloudTranscriptionJobStore.removeStaleTemporaryArtifacts()
                cloudReconciliation = cloudTranscriptionJobStore.reconcile(
                    history: savedHistory,
                    audioRoot: audioDirectory
                )
                let historyStore = pipelineHistoryStore
                do {
                    savedHistory = try LegacyNoteTitleMigration.migrate(history: savedHistory) { item in
                        try historyStore.update(item)
                    }
                } catch {
                    print("Failed to migrate legacy note titles: \(error)")
                }
                let referencedAudioFileNames = Set(savedHistory.compactMap(\.audioFileName))
                let referencedTranscriptFileNames = Set(savedHistory.compactMap(\.transcriptFileName))
                if shouldBootstrapAssetReferenceSnapshot {
                    _ = pipelineHistoryStore.bootstrapAssetReferenceSnapshot(
                        audioFileNames: referencedAudioFileNames,
                        transcriptFileNames: referencedTranscriptFileNames
                    )
                }
                let protectedInflightAudioFileNames = Self.protectedInflightAudioFileNames(
                    store: recordingJournalStore
                )
                if referenceTrust.permitsStartupReferenceCleanup {
                    let sweepReferenceTrust = referenceTrust
                    let sweepNow = Date()
                    let speakerLabelStore = SpeakerLabelStore(
                        directory: storageLayout.speakerLabelsDirectory
                            .appendingPathComponent(SpeakerLabelController.notesFolderName, isDirectory: true)
                    )
                    let storedNoteIDs = Set(savedHistory.map(\.id))
                    // Notes in an archived history can still come back, and
                    // their labels aren't in the archive.
                    if historyStartup.state.snapshots.isEmpty {
                        Task.detached(priority: .background) {
                            speakerLabelStore.sweep(keeping: storedNoteIDs, savedBefore: sweepNow)
                        }
                    }
                    Task.detached(priority: .background) {
                        startupNoteAssetStore.sweepOrphans(
                            referencedAudioFileNames: referencedAudioFileNames,
                            referencedTranscriptFileNames: referencedTranscriptFileNames,
                            protectedInflightAudioFileNames: protectedInflightAudioFileNames,
                            referenceTrust: sweepReferenceTrust,
                            now: sweepNow
                        )
                    }
                }
            } else {
                print("Skipping history startup work because persistent history is unavailable.")
            }
        } else if historyStartup.permitsUnresolvedArchiveStartup {
            Self.recoverRecordingJournalsBeforeHistoryLoad(
                recordingJournalStore: recordingJournalStore,
                historyStore: pipelineHistoryStore,
                storageLayout: storageLayout
            )
            savedHistory = pipelineHistoryStore.loadAllHistory()
            if pipelineHistoryStore.availability == .ready {
                savedHistory = Self.markInterruptedRecoveryPlaceholders(
                    in: savedHistory,
                    store: pipelineHistoryStore
                )
                try? cloudTranscriptionJobStore.removeStaleTemporaryArtifacts()
                cloudReconciliation = cloudTranscriptionJobStore.reconcile(
                    history: savedHistory,
                    audioRoot: audioDirectory
                )
                let historyStore = pipelineHistoryStore
                do {
                    savedHistory = try LegacyNoteTitleMigration.migrate(history: savedHistory) { item in
                        try historyStore.update(item)
                    }
                } catch {
                    print("Failed to migrate legacy note titles: \(error)")
                }
            }
            print("Skipping automatic archive snapshot cleanup because an archived history remains unresolved.")
        } else {
            print("Skipping history startup work because persistent history is unavailable.")
        }
        let storedInputID = AudioInputDevice.normalized(
            UserDefaults.standard.string(forKey: selectedMicrophoneStorageKey) ?? ""
        )
        let storedMicrophoneDeviceID = UserDefaults.standard.string(
            forKey: selectedMicrophoneDeviceStorageKey
        )
        let selectedMicrophoneDeviceID = AudioInputDevice.normalizedMicrophoneDeviceID(
            storedMicrophoneDeviceID
                ?? (AudioInputDevice.isMicrophoneOnly(storedInputID) ? storedInputID : nil)
        )
        let selectedMicrophoneID = AudioInputDevice.isSpecialInput(storedInputID)
            ? storedInputID
            : selectedMicrophoneDeviceID
        let shouldRestoreMutedAudio = UserDefaults.standard.bool(forKey: pendingMutedAudioRestoreStorageKey)

        self.localAIServerManager = localAIServerManager
        let localAIWorkflow = LocalAIModelWorkflow(
            dependencies: dependencies.localAI,
            serverManager: localAIServerManager
        )
        self.localAIWorkflow = localAIWorkflow
        self.contextService = Self.makeAppContextService(
            choice: contextBackendChoice,
            apiKey: apiKey,
            baseURL: apiBaseURL,
            customContextPrompt: customContextPrompt,
            contextScreenshotMaxDimension: contextScreenshotMaxDimension,
            desktopScreenshotFallbackEnabled: desktopScreenshotFallbackEnabled,
            localServerManager: localAIServerManager,
            localAIAvailability: dependencies.localAI.processingAvailability()
        )
        self.hasCompletedSetup = hasCompletedSetup
        self.transcriptionEnabled = transcriptionEnabled
        self.apiKey = apiKey
        self.apiBaseURL = apiBaseURL
        self.transcriptionAPIURL = transcriptionAPIURL
        self.transcriptionAPIKey = transcriptionAPIKey
        self.transcriptionModel = transcriptionModel
        self.postProcessingModel = postProcessingModel
        self.postProcessingFallbackState = postProcessingFallback
        self.contextModel = contextModel
        self.meetingSummaryModel = meetingSummaryModel
        self.meetingSummaryFallbackState = meetingSummaryFallback
        self.meetingSummaryOutputLanguage = meetingSummaryOutputLanguage
        self.postProcessingBackendChoice = postProcessingBackendChoice
        self.contextBackendChoice = contextBackendChoice
        self.contextModelCapabilityWarning = nil
        self.meetingSummaryBackendChoice = meetingSummaryBackendChoice
        self.holdShortcut = shortcuts.hold
        self.toggleShortcut = shortcuts.toggle
        self.recordingCancelShortcut = recordingCancelShortcut
        self.copyAgainShortcut = shortcuts.copyAgain
        self.savedHoldCustomShortcut = savedHoldCustomShortcut.binding
        self.savedToggleCustomShortcut = savedToggleCustomShortcut.binding
        self.savedRecordingCancelCustomShortcut = savedRecordingCancelCustomShortcut.binding
        self.savedCopyAgainCustomShortcut = savedCopyAgainCustomShortcut.binding
        self.isCommandModeEnabled = isCommandModeEnabled
        self.commandModeStyle = commandModeStyle
        self.commandModeManualModifier = commandModeManualModifier
        self.customVocabulary = customVocabulary
        self.customSystemPrompt = customSystemPrompt
        self.customContextPrompt = customContextPrompt
        self.instructionExecutionGuardEnabled = instructionExecutionGuardEnabled
        self.desktopScreenshotFallbackEnabled = desktopScreenshotFallbackEnabled
        self.contextScreenshotMaxDimension = contextScreenshotMaxDimension
        self.customSystemPromptLastModified = customSystemPromptLastModified
        self.customContextPromptLastModified = customContextPromptLastModified
        self.shortcutStartDelay = shortcutStartDelay
        self.doubleTapToToggleEnabled = UserDefaults.standard.bool(forKey: doubleTapToToggleStorageKey)
        self.holdShortcutPostProcessingPreference = ShortcutPostProcessingPreference.load(
            from: .standard,
            key: ShortcutPostProcessingPreference.holdStorageKey
        )
        self.toggleShortcutPostProcessingPreference = ShortcutPostProcessingPreference.load(
            from: .standard,
            key: ShortcutPostProcessingPreference.toggleStorageKey
        )
        self.originalFieldInsertionEnabled = OriginalFieldInsertionPreference.load(from: .standard)
        self.preserveClipboard = preserveClipboard
        self.keepDictationInClipboardHistory = keepDictationInClipboardHistory
        self.realtimeStreamingEnabled = realtimeStreamingEnabled
        self.realtimeStreamingModel = realtimeStreamingModel
        self.showRealtimeTranscriptionOption = showRealtimeTranscriptionOption
        self.dictationAudioInterruptionEnabled = dictationAudioInterruptionEnabled
        self.recordingOverlayLayout = recordingOverlayLayout
        self.overlayWaveformDisplayMode = overlayWaveformDisplayMode
        self.googleCalendarAccounts = storedGoogleCalendarAccounts.map { GoogleCalendarAccountState(record: $0) }
        // An old sign-in a failed delete left behind (CodeRabbit #930). Only
        // in the app: a bare test runner has no bundle identifier, so its
        // Keychain service would be the installed Quill's.
        if Bundle.main.bundleIdentifier != nil, !storedGoogleCalendarAccounts.isEmpty {
            GoogleCalendarTokenKeychain.removeOrphanedLegacyItem(records: storedGoogleCalendarAccounts, keychain: Self.googleCalendarTokenKeychain)
        }
        self.calendarRecordingRemindersEnabled = calendarRecordingRemindersEnabled
        self.calendarRecordingReminderLeadMinutes = calendarRecordingReminderLeadMinutes
        self.calendarRecordingReminderRefreshIntervalMinutes = calendarRecordingReminderRefreshIntervalMinutes
        self.overlayManager.setRecordingOverlayLayout(recordingOverlayLayout)
        self.overlayManager.setWaveformDisplayMode(overlayWaveformDisplayMode)
        self.isPressEnterVoiceCommandEnabled = isPressEnterVoiceCommandEnabled
        self.alertSoundsEnabled = alertSoundsEnabled
        self.useLocalTranscription = useLocalTranscription
        self.localWhisperPath = localWhisperPath
        self.useLegacyMlxWhisper = useLegacyMlxWhisper
        self.showLegacyMlxWhisperOptions = showLegacyMlxWhisperOptions
        self.disableContextCapture = disableContextCapture
        self.disableAutoPaste = disableAutoPaste
        self.disablePostProcessing = disablePostProcessing
        self.disableMeetingSummary = disableMeetingSummary
        self.transcriptionLanguage = transcriptionLanguage
        self.outputLanguage = outputLanguage
        self.localTranscriptionModel = localTranscriptionModel
        self.localAITranscriptionModelID = UserDefaults.standard
            .string(forKey: localAITranscriptionModelStorageKey)
        self.soundVolume = soundVolume
        self.voiceMacros = initialMacros
        let loadedHistory = RecentlyDeletedPolicy.partition(savedHistory)
        self.pipelineHistory = loadedHistory.live
        self.recentlyDeletedNotes = loadedHistory.deleted
        self.isHistoryUnavailable = historyStartup.state.isHistoryUnavailable
        self.historyArchiveSafety = historyStartup.state.archiveSafety
        self.historyRecoverySnapshots = historyStartup.state.snapshots
        self.historyPersistenceWarning = historyStartup.state.showsPersistenceWarning
            ? QuillUserIssueRecord(code: .historyPersistenceUnavailable)
            : nil
        self.hasAccessibility = initialAccessibility
        self.hasScreenRecordingPermission = initialScreenCapturePermission
        self.launchAtLogin = SMAppService.mainApp.status == .enabled
        self.selectedMicrophoneDeviceID = selectedMicrophoneDeviceID
        self.selectedMicrophoneID = selectedMicrophoneID
        UserDefaults.standard.set(
            selectedMicrophoneDeviceID,
            forKey: selectedMicrophoneDeviceStorageKey
        )
        // The notices saved with the notes, read with them, so a relaunch
        // shows what was dismissed or unchanged at once (#824).
        applyNoticeState(pipelineHistoryStore.noticeState())
        scheduleNoteBrowserTranscriptionModeNormalizationForSelectedInput()
        self.precomputeMacros()
        transcriptionRetryWorkflow.onEvent = { [weak self] event in
            self?.applyTranscriptionRetryWorkflowEvent(event)
        }
        self.nativeWhisperWorkflow.onEvent = { [weak self] event in
            self?.applyNativeWhisperModelWorkflowEvent(event)
        }
        self.localAIWorkflow.onEvent = { [weak self] event in
            self?.applyLocalAIModelWorkflowEvent(event)
        }
        // Cloud transcriptions left from the last run show as running only
        // while startup actually resumes them.
        let launchCloudTranscribingIDs = Set(
            savedHistory.filter { $0.machineStatus == .cloudTranscribing }.map(\.id)
        )
        if let cloudReconciliation {
            let cloudDependenciesFactory = dependencies
                .makeRetryCloudTranscriptionDependencies
            // The install cache isn't loaded at launch, so this resume uses
            // the fallback as stored; one not downloaded fails like its primary.
            let postProcessingService = Self.makePostProcessingService(
                choice: postProcessingBackendChoice,
                apiKey: apiKey,
                baseURL: apiBaseURL,
                fallback: postProcessingFallbackState,
                instructionExecutionGuardEnabled: instructionExecutionGuardEnabled,
                localServerManager: localAIServerManager,
                localAIAvailability: dependencies.localAI.processingAvailability()
            )
            let capturedVoiceMacros = initialMacros
            Task { @MainActor [weak self] in
                self?.scheduleCloudTranscriptionAutoResume(
                    cloudReconciliation,
                    cloudDependenciesFactory: cloudDependenciesFactory,
                    postProcessingService: postProcessingService,
                    voiceMacros: capturedVoiceMacros
                )
                self?.markStoppedCloudTranscriptions(among: launchCloudTranscribingIDs)
            }
        } else if !launchCloudTranscribingIDs.isEmpty {
            Task { @MainActor [weak self] in
                self?.markStoppedCloudTranscriptions(among: launchCloudTranscribingIDs)
            }
        }

        speechRecognitionAuthorizationStatus = Self.currentSpeechRecognitionAuthorizationStatus()
        refreshAvailableMicrophones()
        installAudioDeviceObservers()

        if shortcuts.didUpdateHoldStoredValue {
            persistShortcut(shortcuts.hold, key: holdShortcutStorageKey)
        }
        if shortcuts.didUpdateToggleStoredValue {
            persistShortcut(shortcuts.toggle, key: toggleShortcutStorageKey)
        }
        if shortcuts.didUpdateCopyAgainStoredValue {
            persistShortcut(shortcuts.copyAgain, key: copyAgainShortcutStorageKey)
        }
        if savedHoldCustomShortcut.didUpdateStoredValue {
            persistOptionalShortcut(savedHoldCustomShortcut.binding, key: savedHoldCustomShortcutStorageKey)
        }
        if savedToggleCustomShortcut.didUpdateStoredValue {
            persistOptionalShortcut(savedToggleCustomShortcut.binding, key: savedToggleCustomShortcutStorageKey)
        }
        if storedRecordingCancelShortcut.binding == nil || storedRecordingCancelShortcut.didNormalize {
            persistShortcut(recordingCancelShortcut, key: recordingCancelShortcutStorageKey)
        }
        if savedRecordingCancelCustomShortcut.didUpdateStoredValue {
            persistOptionalShortcut(savedRecordingCancelCustomShortcut.binding, key: savedRecordingCancelCustomShortcutStorageKey)
        }
        if savedCopyAgainCustomShortcut.didUpdateStoredValue {
            persistOptionalShortcut(savedCopyAgainCustomShortcut.binding, key: savedCopyAgainCustomShortcutStorageKey)
        }

        if shouldRestoreMutedAudio {
            _ = SystemAudioStatus.setDefaultOutputMuted(false)
            UserDefaults.standard.removeObject(forKey: pendingMutedAudioRestoreStorageKey)
        }

        historyWorkflow.onEvent = { [weak self] event in
            self?.applyHistoryWorkflowEvent(event)
        }
        meetingSummaryWorkflow.onEvent = { [weak self] event in
            self?.applyMeetingSummaryWorkflowEvent(event)
        }

        overlayManager.onStopButtonPressed = { [weak self] in
            DispatchQueue.main.async {
                self?.handleOverlayStopButtonPressed()
            }
        }
        overlayManager.onSelectInput = { [weak self] sourceID in
            DispatchQueue.main.async {
                self?.selectAudioSource(withID: sourceID)
            }
        }
        Task { @MainActor [weak self] in
            self?.meetingReminderOverlayManager.onStart = { [weak self] schedule in
                guard let self,
                      !self.isRecording,
                      self.recordingStartAdmissionLifecycle.isIdle,
                      self.physicalAudioStartLifecycle.isIdle else {
                    return
                }
                self.activeRecordingCalendarSnapshot = RecordingCalendarSnapshot(
                    eventID: schedule.event.id,
                    calendarID: schedule.event.calendarID,
                    title: schedule.event.title,
                    startDate: schedule.event.start,
                    endDate: schedule.event.end,
                    matchSource: CalendarMatchSource.calendarNotification.rawValue,
                    attendeeNames: schedule.event.attendees.compactMap { attendee in
                        attendee.displayName ?? attendee.email
                    },
                    provider: schedule.event.provider.rawValue
                )
                self.startRecordingFromCalendarReminder()
            }
        }

        // Only a complete, trusted history can say which notes are gone.
        if !historyStartup.state.isHistoryUnavailable,
           pipelineHistoryStore.availability == .ready,
           pipelineHistoryStore.referenceTrust.permitsStartupReferenceCleanup {
            pruneWarningBannerState(keepingNoteIDs: Set(pipelineHistory.map(\.id)))
        }

        if apiKeyLoad.keychainUnreadable {
            unreadableAPIKeyAccounts.insert(apiKeyStorageKey)
        }
        if transcriptionAPIKeyLoad.keychainUnreadable {
            unreadableAPIKeyAccounts.insert(transcriptionAPIKeyStorageKey)
        }
        switch (apiKeyLoad.keychainUnreadable, transcriptionAPIKeyLoad.keychainUnreadable) {
        case (true, true):
            errorMessage = localizedCatalogString(
                "Couldn't read the API keys from the Keychain. Enter them again in Settings."
            )
        case (true, false):
            errorMessage = localizedCatalogString(
                "Couldn't read the API key from the Keychain. Enter it again in Settings."
            )
        case (false, true):
            errorMessage = localizedCatalogString(
                "Couldn't read the transcription API key from the Keychain. Enter it again in Settings."
            )
        case (false, false):
            break
        }

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                refreshAllLocalAIInstallStates()
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    refreshAllLocalAIInstallStates()
                }
            }
        }
    }

    deinit {
        removeAudioDeviceObservers()
    }

    @MainActor
    func startLocalAIIdleShutdownMonitoring() {
        localAIWorkflow.startIdleShutdownMonitoring()
    }

    @MainActor
    func stopLocalAIIdleShutdownMonitoring() {
        localAIWorkflow.stopIdleShutdownMonitoring()
    }

    @MainActor
    func localAIInstallState(
        for model: LocalAIModel
    ) -> LocalAIModelInstallViewState {
        localAIWorkflow.installState(for: model)
    }

    @MainActor
    func refreshAllLocalAIInstallStates() {
        localAIWorkflow.refreshAllInstallStates()
    }

    @MainActor
    func waitForLocalAIInstallStateRefresh() async {
        await localAIWorkflow.waitForInitialStatusRefresh()
    }

    @MainActor
    func waitForLocalAIInstallsToQuiesce() async {
        await localAIWorkflow.waitForInstallsToQuiesce()
    }

    @MainActor
    private func initializeMeetingSummarySettingsIfNeeded() {
        guard !UserDefaults.standard.bool(
            forKey: meetingSummarySettingsInitializedStorageKey
        ) else {
            return
        }

        if let readyChoice = readyAIProcessingChoice(
            preferred: meetingSummaryBackendChoice,
            for: .meetingSummary
        ) {
            applyAIProcessingChoice(readyChoice, for: .meetingSummary)
            disableMeetingSummary = false
        } else {
            disableMeetingSummary = true
        }
        UserDefaults.standard.set(
            true,
            forKey: meetingSummarySettingsInitializedStorageKey
        )
    }

    @MainActor
    private func applyLocalAIModelWorkflowEvent(
        _ event: LocalAIModelWorkflowEvent
    ) {
        switch event {
        case .stateChanged(let state):
            localAIInstallStates = state.installStates

        case .installOutcome(let model, let outcome):
            switch outcome {
            case .readyAndAvailable:
                applyReadyLocalAIModelToWaitingFeatures(model)
            case .succeededButUnavailable, .cancelled, .failed:
                clearPendingLocalAISelections(forModelID: model.id)
                // The replaced model stays, still offering the update.
                localAIReplacementsInProgress.removeValue(forKey: model.id)
            }

        case .deletionOutcome:
            break

        case .initialStatusRefreshCompleted(let deferredModelIDs):
            normalizeAIProcessingChoices()
            initializeMeetingSummarySettingsIfNeeded()
            resumeDeferredLocalAIRequests(deferredModelIDs: deferredModelIDs)
        }
    }

    @MainActor
    private func resumeDeferredLocalAIRequests(deferredModelIDs: Set<String>) {
        let pendingModelIDs = Set(pendingLocalAISelections.values)
        for modelID in pendingModelIDs {
            guard let model = LocalAIModelCatalog.model(id: modelID),
                  !localAIWorkflow.isDeletionRequested(modelID) else {
                clearPendingLocalAISelections(forModelID: modelID)
                continue
            }
            guard isLocalAIModelAvailable(model) else {
                clearPendingLocalAISelections(forModelID: modelID)
                localAIWorkflow.markUnavailable(model)
                continue
            }
            if localAIInstallState(for: model).status.isUsable {
                applyReadyLocalAIModelToWaitingFeatures(model)
            }
        }

        for modelID in deferredModelIDs {
            guard let model = LocalAIModelCatalog.model(id: modelID),
                  !localAIWorkflow.isDeletionRequested(modelID) else {
                clearPendingLocalAISelections(forModelID: modelID)
                continue
            }
            guard isLocalAIModelAvailable(model) else {
                clearPendingLocalAISelections(forModelID: modelID)
                localAIWorkflow.markUnavailable(model)
                continue
            }
            if localAIInstallState(for: model).status.isUsable {
                applyReadyLocalAIModelToWaitingFeatures(model)
            } else {
                localAIWorkflow.startInstall(model)
            }
        }
    }

    @MainActor
    func currentAIProcessingChoice(
        for feature: AIProcessingFeature
    ) -> AIProcessingBackendChoice {
        switch feature {
        case .postProcessing: return postProcessingBackendChoice
        case .context: return contextBackendChoice
        case .meetingSummary: return meetingSummaryBackendChoice
        }
    }

    @MainActor
    private func applyAIProcessingChoice(
        _ choice: AIProcessingBackendChoice,
        for feature: AIProcessingFeature
    ) {
        guard currentAIProcessingChoice(for: feature) != choice else { return }
        switch feature {
        case .postProcessing:
            postProcessingBackendChoice = choice
        case .context:
            contextBackendChoice = choice
        case .meetingSummary:
            meetingSummaryBackendChoice = choice
        }
    }

    @MainActor
    private func setPendingLocalAIModelID(
        _ modelID: String?,
        for feature: AIProcessingFeature
    ) {
        guard pendingLocalAISelections[feature] != modelID else { return }
        if let modelID {
            pendingLocalAISelections[feature] = modelID
        } else {
            pendingLocalAISelections.removeValue(forKey: feature)
        }
    }

    @MainActor
    private func clearPendingLocalAISelections(forModelID modelID: String) {
        dropModelPopoverTurnOn(modelID: modelID)
        if pendingLocalAITranscriptionModelID == modelID {
            pendingLocalAITranscriptionModelID = nil
        }
        let filtered = pendingLocalAISelections.filter { $0.value != modelID }
        guard filtered != pendingLocalAISelections else { return }
        pendingLocalAISelections = filtered
    }

    @MainActor
    private func waitingFeatures(for model: LocalAIModel) -> [AIProcessingFeature] {
        pendingLocalAISelections.compactMap {
            $0.value == model.id ? $0.key : nil
        }
    }

    @MainActor
    func selectedOrPendingLocalAIModel(
        for feature: AIProcessingFeature
    ) -> LocalAIModel? {
        let currentChoice = currentAIProcessingChoice(for: feature)
        let modelID = pendingLocalAISelections[feature]
            ?? (currentChoice.isLocal ? currentChoice.modelID : nil)
        return modelID.flatMap(LocalAIModelCatalog.model(id:))
    }

    @MainActor
    func pendingLocalAIModelID(
        for feature: AIProcessingFeature
    ) -> String? {
        pendingLocalAISelections[feature]
    }

    /// A model this Mac can run that isn't downloaded, isn't downloading
    /// (a cancel still finishing counts as stopped) or being deleted, and
    /// shows no error, so Download applies it. False until the install
    /// states are known.
    @MainActor
    func localAIModelNeedsDownload(_ model: LocalAIModel) -> Bool {
        guard localAIWorkflow.state.hasCompletedInitialStatusRefresh,
              isLocalAIModelAvailable(model),
              !localAIWorkflow.isDeletionRequested(model.id) else {
            return false
        }
        let state = localAIInstallState(for: model)
        guard !state.isInstalling || state.progress.isCancelled,
              state.issue == nil else {
            return false
        }
        switch state.status {
        case .notInstalled, .partial: return true
        case .ready, .updateAvailable, .corrupt: return false
        }
    }

    /// Native Whisper's counterpart of `localAIModelNeedsDownload`.
    @MainActor
    var nativeWhisperNeedsDownload: Bool {
        guard !isInstallingNativeWhisper || nativeWhisperInstallProgress.isCancelled,
              nativeWhisperInstallIssue == nil,
              nativeWhisperInstallError == nil else {
            return false
        }
        switch nativeWhisperInstallStatus {
        case .notInstalled, .partial: return true
        case .ready, .corrupt: return false
        }
    }

    @MainActor
    func discardPendingLocalAISelection(for feature: AIProcessingFeature) {
        setPendingLocalAIModelID(nil, for: feature)
    }

    @MainActor
    func discardUndownloadedLocalAISelections() {
        let isDownloadKept: (String) -> Bool = { modelID in
            guard let model = LocalAIModelCatalog.model(id: modelID) else {
                return false
            }
            let state = self.localAIInstallState(for: model)
            return state.isInstalling
                || state.progress.isCancelled
                || state.issue != nil
        }
        // A transcription pick stays only while its download runs or is about
        // to apply; a failed or cancelled one must not switch later.
        if let modelID = pendingLocalAITranscriptionModelID {
            let state = LocalAIModelCatalog.model(id: modelID).map { localAIInstallState(for: $0) }
            if state.map({ !$0.isInstalling && !$0.status.isUsable }) ?? true {
                pendingLocalAITranscriptionModelID = nil
            }
        }
        if willAutoSelectNativeWhisperWhenReady,
           !isInstallingNativeWhisper,
           nativeWhisperInstallStatus != .ready {
            pendingNativeWhisperAutoSelectionModelID = nil
        }
        let retainedSelections = pendingLocalAISelections.filter { _, modelID in
            isDownloadKept(modelID)
        }
        guard retainedSelections != pendingLocalAISelections else { return }
        pendingLocalAISelections = retainedSelections
    }

    @MainActor
    func commitModelSettingsDrafts(
        transcriptionEnabled requestedTranscriptionEnabled: Bool,
        transcriptionChoice: TranscriptionBackendChoice,
        postProcessingEnabled requestedPostProcessingEnabled: Bool,
        postProcessingChoice: AIProcessingBackendChoice,
        contextEnabled requestedContextEnabled: Bool,
        contextChoice: AIProcessingBackendChoice,
        meetingSummaryEnabled requestedMeetingSummaryEnabled: Bool,
        meetingSummaryChoice: AIProcessingBackendChoice
    ) {
        discardUndownloadedLocalAISelections()

        if requestedTranscriptionEnabled,
           let readyChoice = readyNoteBrowserTranscriptionChoice(
                preferred: transcriptionChoice
           ) {
            applyNoteBrowserTranscriptionChoice(readyChoice)
            transcriptionEnabled = true
        } else {
            transcriptionEnabled = false
        }

        commitAIProcessingSettingsDraft(
            feature: .postProcessing,
            isEnabled: requestedPostProcessingEnabled,
            preferredChoice: postProcessingChoice
        )
        commitAIProcessingSettingsDraft(
            feature: .context,
            isEnabled: requestedContextEnabled,
            preferredChoice: contextChoice
        )
        commitAIProcessingSettingsDraft(
            feature: .meetingSummary,
            isEnabled: requestedMeetingSummaryEnabled,
            preferredChoice: meetingSummaryChoice
        )
    }

    @MainActor
    func reconcileModelSelectionsAfterSettingsDismissal() {
        commitModelSettingsDrafts(
            transcriptionEnabled: transcriptionEnabled,
            transcriptionChoice: currentNoteBrowserTranscriptionChoice,
            postProcessingEnabled: !disablePostProcessing,
            postProcessingChoice: postProcessingBackendChoice,
            contextEnabled: !disableContextCapture,
            contextChoice: contextBackendChoice,
            meetingSummaryEnabled: !disableMeetingSummary,
            meetingSummaryChoice: meetingSummaryBackendChoice
        )
    }

    @MainActor
    private func setAIProcessingFeatureEnabled(
        _ isEnabled: Bool,
        for feature: AIProcessingFeature
    ) {
        switch feature {
        case .postProcessing:
            disablePostProcessing = !isEnabled
        case .context:
            disableContextCapture = !isEnabled
        case .meetingSummary:
            disableMeetingSummary = !isEnabled
        }
    }

    @MainActor
    private func updateContextModelCapabilityWarning(
        for choice: AIProcessingBackendChoice? = nil
    ) {
        let choice = choice ?? contextBackendChoice
        guard !isAIProcessingChoiceCompatible(choice, for: .context) else {
            contextModelCapabilityWarning = nil
            return
        }
        contextModelCapabilityWarning = [
            localizedCatalogString("This model does not support screen Context."),
            localizedCatalogString("Choose an image-capable model to enable Context.")
        ].joined(separator: " ")
    }

    @MainActor
    private func commitAIProcessingSettingsDraft(
        feature: AIProcessingFeature,
        isEnabled: Bool,
        preferredChoice: AIProcessingBackendChoice
    ) {
        guard isEnabled,
              isAIProcessingChoiceCompatible(preferredChoice, for: feature),
              let readyChoice = readyAIProcessingChoice(
                preferred: preferredChoice,
                for: feature
              ) else {
            setAIProcessingFeatureEnabled(false, for: feature)
            if feature == .context { updateContextModelCapabilityWarning() }
            return
        }

        applyAIProcessingChoice(readyChoice, for: feature)
        setAIProcessingFeatureEnabled(true, for: feature)
        if feature == .context { updateContextModelCapabilityWarning() }
    }

    @MainActor
    func isLocalAIModelAvailable(_ model: LocalAIModel) -> Bool {
        guard localAIWorkflow.canonicalModel(for: model) != nil else {
            return false
        }
        return localAIWorkflow.isModelAvailable(model)
    }

    @MainActor
    func isAIProcessingChoiceAvailable(
        _ choice: AIProcessingBackendChoice,
        for feature: AIProcessingFeature
    ) -> Bool {
        guard isAIProcessingChoiceCompatible(choice, for: feature) else {
            return false
        }
        switch choice {
        case .cloud:
            return true
        case .localAI(let modelID):
            guard let model = LocalAIModelCatalog.model(id: modelID) else {
                return false
            }
            return isLocalAIModelAvailable(model)
        }
    }

    @MainActor
    func isAIProcessingBackendReady(
        for feature: AIProcessingFeature
    ) -> Bool {
        isAIProcessingChoiceReady(
            currentAIProcessingChoice(for: feature),
            for: feature
        )
    }

    @MainActor
    func isAIProcessingChoiceReady(
        _ choice: AIProcessingBackendChoice,
        for feature: AIProcessingFeature
    ) -> Bool {
        guard isAIProcessingChoiceCompatible(choice, for: feature) else {
            return false
        }
        switch choice {
        case .cloud:
            return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .localAI(let modelID):
            guard localAIWorkflow.state.hasCompletedInitialStatusRefresh,
                  let model = LocalAIModelCatalog.model(id: modelID),
                  isLocalAIModelAvailable(model) else {
                return false
            }
            return localAIInstallState(for: model).status.isUsable
        }
    }

    @MainActor
    private func readyAIProcessingChoice(
        preferred: AIProcessingBackendChoice? = nil,
        for feature: AIProcessingFeature
    ) -> AIProcessingBackendChoice? {
        if let preferred {
            guard isAIProcessingChoiceCompatible(preferred, for: feature) else {
                return nil
            }
            if case .localAI(let modelID) = preferred,
               let model = LocalAIModelCatalog.model(id: modelID),
               !isLocalAIModelAvailable(model) {
                return nil
            }
            if isAIProcessingChoiceReady(preferred, for: feature) {
                return preferred
            }
        }
        let currentChoice = currentAIProcessingChoice(for: feature)
        guard isAIProcessingChoiceCompatible(currentChoice, for: feature) else {
            return nil
        }
        if case .localAI(let modelID) = currentChoice,
           let model = LocalAIModelCatalog.model(id: modelID),
           !isLocalAIModelAvailable(model) {
            return nil
        }
        if isAIProcessingChoiceReady(currentChoice, for: feature) {
            return currentChoice
        }

        let availability = dependencies.localAI.processingAvailability()
        if localAIWorkflow.state.hasCompletedInitialStatusRefresh, availability.isSupported {
            let readyModels = availability.availableModels.filter {
                $0.capabilities.supports(feature.modelFeature)
                    && (feature != .context || $0.capabilities.modalities.contains(.image))
                    && localAIInstallState(for: $0).status.isUsable
            }
            let preferredModel = availability.recommendedModel.flatMap { recommended in
                readyModels.first { $0.id == recommended.id }
            } ?? readyModels.first
            if let preferredModel {
                return .localAI(modelID: preferredModel.id)
            }
        }

        if preferred?.isLocal == true || (preferred == nil && currentChoice.isLocal) {
            return nil
        }
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let cloudChoice = AIProcessingBackendChoice.cloud(
            modelID: resolvedCloudModelID(for: feature)
        )
        return isAIProcessingChoiceCompatible(cloudChoice, for: feature)
            ? cloudChoice
            : nil
    }

    @MainActor
    private func unavailableLocalAIChoiceDisplay(
        for feature: AIProcessingFeature
    ) -> AIProcessingChoiceDisplay? {
        let choice = currentAIProcessingChoice(for: feature)
        guard case .localAI(let modelID) = choice else {
            return nil
        }
        let model = LocalAIModelCatalog.model(id: modelID)
        guard model == nil || !isLocalAIModelAvailable(model!) else {
            return nil
        }

        let unavailableReason: String
        let title: String
        if let model {
            title = model.displayName
            unavailableReason = localizedCatalogString(
                "This on-device model is unavailable and cannot be used on this Mac."
            )
        } else if modelID == "qwen2.5-1.5b-instruct" {
            title = "Qwen2.5 1.5B Instruct"
            unavailableReason = localizedCatalogString(
                "This on-device model is no longer available and cannot be used."
            )
        } else {
            title = localizedCatalogString("Previously selected on-device model")
            switch feature {
            case .context:
                unavailableReason = localizedCatalogString(
                    "The previously selected on-device model is no longer available. Context requires an image-capable model."
                )
            case .postProcessing, .meetingSummary:
                unavailableReason = localizedCatalogString(
                    "The previously selected on-device model is no longer available. Explicitly select Qwen3.5 4B to continue locally."
                )
            }
        }
        return AIProcessingChoiceDisplay(
            choice: choice,
            section: "On This Mac",
            title: title,
            subtitle: unavailableReason,
            isAvailable: false,
            unavailableReason: unavailableReason,
            isRecommended: false
        )
    }

    @MainActor
    func aiProcessingChoiceDisplays(
        for feature: AIProcessingFeature
    ) -> [AIProcessingChoiceDisplay] {
        let rememberedCloudModel = resolvedCloudModelID(for: feature)
        var cloudModelIDs: [String] = []
        for modelID in ModelConfiguration.llmModels + [rememberedCloudModel] {
            if !modelID.isEmpty, !cloudModelIDs.contains(modelID) {
                cloudModelIDs.append(modelID)
            }
        }
        let cloudDisplays = cloudModelIDs.compactMap { modelID -> AIProcessingChoiceDisplay? in
            let choice = AIProcessingBackendChoice.cloud(modelID: modelID)
            guard isAIProcessingChoiceCompatible(choice, for: feature) else {
                return nil
            }
            return AIProcessingChoiceDisplay(
                choice: choice,
                section: "Cloud",
                title: modelID,
                subtitle: nil,
                isAvailable: true,
                unavailableReason: nil,
                isRecommended: false
            )
        }

        let unavailableLocalDisplays = unavailableLocalAIChoiceDisplay(
            for: feature
        ).map { [$0] } ?? []
        let availability = dependencies.localAI.processingAvailability()
        let localDisplays = LocalAIModelCatalog.all.compactMap {
            model -> AIProcessingChoiceDisplay? in
            let choice = AIProcessingBackendChoice.localAI(modelID: model.id)
            guard isAIProcessingChoiceCompatible(choice, for: feature),
                  availability.isModelSupported(model) else {
                return nil
            }
            // A replaced model is offered only where it is installed (#917).
            if model.replacedByModelID != nil,
               !localAIInstallState(for: model).status.isUsable,
               currentAIProcessingChoice(for: feature) != choice {
                return nil
            }
            return AIProcessingChoiceDisplay(
                choice: choice,
                section: "On This Mac",
                title: model.displayName,
                subtitle: ByteCountFormatter.string(
                    fromByteCount: model.approximateBytes,
                    countStyle: .file
                ),
                isAvailable: true,
                unavailableReason: nil,
                isRecommended: model.id == availability.recommendedModel?.id
            )
        }
        return cloudDisplays + unavailableLocalDisplays + localDisplays
    }

    static func loadFallbackChoice(
        key: String,
        userSelectedKey: String,
        cloudConsentKey: String,
        legacyModelKey: String,
        primary: AIProcessingBackendChoice,
        apiBaseURL: String,
        defaultCloudModelID: String,
        defaults: UserDefaults = .standard
    ) -> AIProcessingFallbackState {
        AIProcessingFallbackChoiceStore.load(
            defaults: defaults,
            key: key,
            userSelectedKey: userSelectedKey,
            cloudConsentKey: cloudConsentKey,
            legacyModelKey: legacyModelKey,
            primary: primary,
            defaultCloudModelID: defaultCloudModelID
        ).reconciled(
            primary: primary,
            apiBaseURL: apiBaseURL,
            defaultCloudModelID: defaultCloudModelID
        )
    }

    func currentAIProcessingFallbackChoice(
        for feature: AIProcessingFeature
    ) -> AIProcessingFallbackChoice {
        currentAIProcessingFallbackState(for: feature).choice
    }

    func currentAIProcessingFallbackState(
        for feature: AIProcessingFeature
    ) -> AIProcessingFallbackState {
        switch feature {
        case .postProcessing: postProcessingFallbackState
        case .meetingSummary: meetingSummaryFallbackState
        case .context: AIProcessingFallbackState(choice: .none, isUserSelected: false)
        }
    }

    /// The fallback the person picked in Settings, judged against the
    /// primary Settings shows (`shownPrimary`), which can be a local model
    /// still downloading. Picking a cloud fallback while that primary is
    /// local is the consent that lets a local primary fall back to the
    /// cloud. The fallback can't be the shown primary's own local model.
    @MainActor
    func selectAIProcessingFallbackChoice(
        _ choice: AIProcessingFallbackChoice,
        for feature: AIProcessingFeature,
        shownPrimary: AIProcessingBackendChoice? = nil
    ) {
        guard feature != .context else { return }
        let shownPrimary = shownPrimary ?? currentAIProcessingChoice(for: feature)
        var choice = choice
        if case .cloud(let modelID) = choice {
            let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            choice = .cloud(modelID: trimmed)
        }
        // A cloud fallback equal to the shown primary would never run.
        if choice.isCloud, choice.backendChoice == shownPrimary { return }
        // A local model must be one the picker offers as pickable: not the
        // primary's own model, and one this Mac can run.
        if choice.isLocal {
            guard aiProcessingFallbackChoiceDisplays(for: feature, shownPrimary: shownPrimary)
                .contains(where: { AIProcessingFallbackChoice($0.choice) == choice && $0.isAvailable }) else {
                return
            }
        }
        let state = AIProcessingFallbackState(
            choice: choice,
            isUserSelected: true,
            cloudConsent: shownPrimary.isLocal
                ? AIProcessingCloudConsent(
                    localModelID: shownPrimary.modelID,
                    apiBaseURL: apiBaseURL
                )
                : nil
        )
        switch feature {
        case .postProcessing:
            if postProcessingFallbackState == state {
                persistFallbackState(for: feature)
            } else {
                postProcessingFallbackState = state
            }
        case .meetingSummary:
            if meetingSummaryFallbackState == state {
                persistFallbackState(for: feature)
            } else {
                meetingSummaryFallbackState = state
            }
        case .context:
            return
        }
    }

    /// The fallback that would actually run for the primary Settings shows:
    /// None for a local primary whose stored cloud fallback has no consent
    /// for it, or whose local fallback is that same model.
    @MainActor
    func effectiveAIProcessingFallbackChoice(
        for feature: AIProcessingFeature,
        shownPrimary: AIProcessingBackendChoice? = nil
    ) -> AIProcessingFallbackChoice {
        let primary = shownPrimary ?? currentAIProcessingChoice(for: feature)
        let state = currentAIProcessingFallbackState(for: feature)
        guard primary.isLocal, state.choice != .none else { return state.choice }
        return state.choice.mayRun(
            for: primary,
            cloudConsent: state.cloudConsent,
            apiBaseURL: apiBaseURL
        ) ? state.choice : .none
    }

    /// The same cloud and local models as the primary picker. The shown
    /// primary's own model is listed but can't be picked. A current
    /// fallback that isn't available stays listed so the picker's
    /// selection always matches.
    @MainActor
    func aiProcessingFallbackChoiceDisplays(
        for feature: AIProcessingFeature,
        shownPrimary: AIProcessingBackendChoice? = nil
    ) -> [AIProcessingChoiceDisplay] {
        let primary = shownPrimary ?? currentAIProcessingChoice(for: feature)
        let current = currentAIProcessingFallbackChoice(for: feature)
        var displays = aiProcessingChoiceDisplays(for: feature).compactMap {
            display -> AIProcessingChoiceDisplay? in
            // Only the primary Settings shows is "the model above", even a
            // pick still waiting for its download. A fallback equal to the
            // model that actually runs never runs (`mayRun`), so the picker
            // shows None for it until that primary changes.
            let isPrimary = display.choice == primary
            // An unavailable row is the primary's own retired model: listed
            // like any primary, never pickable.
            guard display.isAvailable || isPrimary else { return nil }
            // A local model not downloaded yet can be picked, as in every
            // model picker; it runs once downloaded.
            guard isPrimary else { return display }
            let reason = localizedCatalogString("Used as the model above")
            return AIProcessingChoiceDisplay(
                choice: display.choice,
                section: display.section,
                title: display.title,
                subtitle: display.subtitle,
                isAvailable: false,
                unavailableReason: reason,
                isRecommended: display.isRecommended
            )
        }
        if case .localAI(let modelID) = current,
           !displays.contains(where: { $0.choice == .localAI(modelID: modelID) }) {
            let reason = localizedCatalogString(
                "This on-device model is unavailable and cannot be used on this Mac."
            )
            displays.append(
                AIProcessingChoiceDisplay(
                    choice: .localAI(modelID: modelID),
                    section: "On This Mac",
                    title: LocalAIModelCatalog.model(id: modelID)?.displayName ?? modelID,
                    subtitle: reason,
                    isAvailable: false,
                    unavailableReason: reason,
                    isRecommended: false
                )
            )
        }
        if case .cloud(let modelID) = current,
           !displays.contains(where: { $0.choice == .cloud(modelID: modelID) }) {
            let isPrimary = AIProcessingBackendChoice.cloud(modelID: modelID) == primary
            let reason = isPrimary ? localizedCatalogString("Used as the model above") : nil
            let custom = AIProcessingChoiceDisplay(
                choice: .cloud(modelID: modelID),
                section: "Cloud",
                title: modelID,
                subtitle: nil,
                isAvailable: !isPrimary,
                unavailableReason: reason,
                isRecommended: false
            )
            let firstLocal = displays.firstIndex { $0.section != "Cloud" }
            displays.insert(custom, at: firstLocal ?? displays.endIndex)
        }
        return displays
    }

    private func persistFallbackState(for feature: AIProcessingFeature) {
        switch feature {
        case .postProcessing:
            AIProcessingFallbackChoiceStore.save(
                postProcessingFallbackState,
                defaults: .standard,
                key: postProcessingFallbackChoiceStorageKey,
                userSelectedKey: postProcessingFallbackChoiceUserSelectedStorageKey,
                cloudConsentKey: postProcessingFallbackCloudConsentStorageKey
            )
        case .meetingSummary:
            AIProcessingFallbackChoiceStore.save(
                meetingSummaryFallbackState,
                defaults: .standard,
                key: meetingSummaryFallbackChoiceStorageKey,
                userSelectedKey: meetingSummaryFallbackChoiceUserSelectedStorageKey,
                cloudConsentKey: meetingSummaryFallbackCloudConsentStorageKey
            )
        case .context:
            return
        }
    }

    /// Follows a primary change: see `AIProcessingFallbackState.reconciled`.
    private func reconcileFallbackState(for feature: AIProcessingFeature) {
        switch feature {
        case .postProcessing:
            let reconciled = postProcessingFallbackState.reconciled(
                primary: postProcessingBackendChoice,
                apiBaseURL: apiBaseURL,
                defaultCloudModelID: Self.defaultPostProcessingFallbackModel
            )
            if reconciled != postProcessingFallbackState {
                postProcessingFallbackState = reconciled
            }
        case .meetingSummary:
            let reconciled = meetingSummaryFallbackState.reconciled(
                primary: meetingSummaryBackendChoice,
                apiBaseURL: apiBaseURL,
                defaultCloudModelID: Self.defaultMeetingSummaryFallbackModel
            )
            if reconciled != meetingSummaryFallbackState {
                meetingSummaryFallbackState = reconciled
            }
        case .context:
            return
        }
    }

    @MainActor
    func selectAIProcessingBackendChoice(
        _ choice: AIProcessingBackendChoice,
        for feature: AIProcessingFeature
    ) {
        guard isAIProcessingChoiceCompatible(choice, for: feature) else {
            if feature == .context {
                disableContextCapture = true
                updateContextModelCapabilityWarning(for: choice)
            }
            return
        }
        switch choice {
        case .cloud(let modelID):
            setPendingLocalAIModelID(nil, for: feature)
            switch feature {
            case .postProcessing:
                if postProcessingModel != modelID {
                    postProcessingModel = modelID
                }
            case .context:
                if contextModel != modelID {
                    contextModel = modelID
                }
            case .meetingSummary:
                if meetingSummaryModel != modelID {
                    meetingSummaryModel = modelID
                }
            }
            applyAIProcessingChoice(choice, for: feature)

        case .localAI(let modelID):
            guard let model = LocalAIModelCatalog.model(id: modelID),
                  isLocalAIModelAvailable(model),
                  !localAIWorkflow.isDeletionRequested(modelID) else {
                return
            }
            guard localAIWorkflow.state.hasCompletedInitialStatusRefresh else {
                setPendingLocalAIModelID(modelID, for: feature)
                return
            }
            if localAIInstallState(for: model).status.isUsable {
                setPendingLocalAIModelID(nil, for: feature)
                applyAIProcessingChoice(choice, for: feature)
            } else {
                setPendingLocalAIModelID(modelID, for: feature)
            }
        }
    }

    @MainActor
    func installLocalAIModel(
        _ model: LocalAIModel,
        autoSelectFor feature: AIProcessingFeature? = nil
    ) {
        guard !isModelTerminationCleanupPending,
              let canonicalModel = localAIWorkflow.canonicalModel(for: model),
              localAIWorkflow.isModelAvailable(canonicalModel),
              !localAIWorkflow.isDeletionRequested(model.id) else {
            return
        }
        // #917: a replaced model updates by installing its replacement; once
        // that is ready, the settings move to it and the old files go.
        if let replacement = LocalAIModelCatalog.replacement(for: canonicalModel) {
            // Only an update whose replacement can start is remembered.
            guard let canonicalReplacement = localAIWorkflow.canonicalModel(for: replacement),
                  localAIWorkflow.isModelAvailable(canonicalReplacement),
                  !localAIWorkflow.isDeletionRequested(replacement.id) else {
                return
            }
            localAIReplacementsInProgress[replacement.id] = canonicalModel.id
            installLocalAIModel(replacement, autoSelectFor: feature)
            return
        }
        if let feature {
            let choice = AIProcessingBackendChoice.localAI(modelID: canonicalModel.id)
            if isAIProcessingChoiceCompatible(choice, for: feature) {
                setPendingLocalAIModelID(model.id, for: feature)
            } else if feature == .context {
                disableContextCapture = true
                updateContextModelCapabilityWarning(for: choice)
            }
        }
        localAIWorkflow.startInstall(canonicalModel)
    }

    /// The replacement an update of `model` is downloading right now, if any.
    @MainActor
    func localAIReplacementInProgress(for model: LocalAIModel) -> LocalAIModel? {
        guard let replacement = LocalAIModelCatalog.replacement(for: model),
              localAIReplacementsInProgress[replacement.id] == model.id else {
            return nil
        }
        return replacement
    }

    /// Finishes an update of a replaced model once its replacement is ready
    /// (#917): its settings move over, then its files are deleted.
    @MainActor
    private func completeLocalAIReplacement(to replacement: LocalAIModel) {
        guard let replacedID = localAIReplacementsInProgress.removeValue(forKey: replacement.id),
              let replaced = LocalAIModelCatalog.model(id: replacedID),
              localAIInstallState(for: replacement).status.isUsable else {
            return
        }
        moveLocalAISettings(from: replaced, to: replacement)
        deleteLocalAIModel(replaced)
    }

    /// Points every setting that names `replaced` at `replacement`: the
    /// features, their fallbacks (still the person's pick if they were), and
    /// selections waiting for a download.
    @MainActor
    private func moveLocalAISettings(
        from replaced: LocalAIModel,
        to replacement: LocalAIModel
    ) {
        // Fallbacks first, so a cloud fallback agreed to for the replaced
        // model carries over before the primary changes and reconciles it.
        postProcessingFallbackState = movedFallbackState(
            postProcessingFallbackState, from: replaced, to: replacement
        )
        meetingSummaryFallbackState = movedFallbackState(
            meetingSummaryFallbackState, from: replaced, to: replacement
        )
        let replacedChoice = AIProcessingBackendChoice.localAI(modelID: replaced.id)
        let replacementChoice = AIProcessingBackendChoice.localAI(modelID: replacement.id)
        for feature in AIProcessingFeature.allCases {
            if currentAIProcessingChoice(for: feature) == replacedChoice,
               isAIProcessingChoiceCompatible(replacementChoice, for: feature) {
                applyAIProcessingChoice(replacementChoice, for: feature)
            }
            if pendingLocalAISelections[feature] == replaced.id {
                setPendingLocalAIModelID(replacement.id, for: feature)
            }
        }
        // A fallback now equal to its primary, or the like, settles here.
        reconcileFallbackState(for: .postProcessing)
        reconcileFallbackState(for: .meetingSummary)
        if replacement.supportsTranscription,
           currentNoteBrowserTranscriptionChoice == .localAI(modelID: replaced.id) {
            setNoteBrowserTranscriptionChoice(.localAI(modelID: replacement.id))
        }
    }

    private func movedFallbackState(
        _ state: AIProcessingFallbackState,
        from replaced: LocalAIModel,
        to replacement: LocalAIModel
    ) -> AIProcessingFallbackState {
        var moved = state
        if moved.choice == .localAI(modelID: replaced.id) {
            moved.choice = .localAI(modelID: replacement.id)
        }
        if let consent = moved.cloudConsent, consent.localModelID == replaced.id {
            moved.cloudConsent = AIProcessingCloudConsent(
                localModelID: replacement.id,
                apiBaseURL: consent.apiBaseURL
            )
        }
        return moved
    }

    /// A saved choice of a replaced model that isn't on this Mac points at
    /// its replacement (#917); an installed one keeps running until updated.
    @MainActor
    private func moveSettingsOffMissingReplacedLocalAIModels() {
        for model in LocalAIModelCatalog.all {
            guard let replacement = LocalAIModelCatalog.replacement(for: model),
                  localAIWorkflow.isModelAvailable(replacement),
                  localAIInstallState(for: model).status == .notInstalled,
                  !localAIWorkflow.isDeletionRequested(model.id) else {
                continue
            }
            moveLocalAISettings(from: model, to: replacement)
        }
    }

    @MainActor
    private func applyReadyLocalAIModelToWaitingFeatures(_ model: LocalAIModel) {
        guard isLocalAIModelAvailable(model),
              localAIInstallState(for: model).status.isUsable else {
            clearPendingLocalAISelections(forModelID: model.id)
            localAIWorkflow.markUnavailable(model)
            return
        }
        // An update of a replaced model moves its settings, consents, and
        // waiting picks before any pick below changes a primary (#917).
        completeLocalAIReplacement(to: model)
        if pendingLocalAITranscriptionModelID == model.id {
            // Like Native Whisper auto-selection, apply the model but leave
            // the transcription on/off setting as the user last set it.
            // Download in the model popover asked for it on.
            pendingLocalAITranscriptionModelID = nil
            setNoteBrowserTranscriptionChoice(.localAI(modelID: model.id))
            if takeModelPopoverTurnOn(.transcription, modelID: model.id) {
                transcriptionEnabled = true
            }
        }
        let choice = AIProcessingBackendChoice.localAI(modelID: model.id)
        for feature in waitingFeatures(for: model) {
            setPendingLocalAIModelID(nil, for: feature)
            guard isAIProcessingChoiceCompatible(choice, for: feature) else {
                setAIProcessingFeatureEnabled(false, for: feature)
                if feature == .context {
                    updateContextModelCapabilityWarning(for: choice)
                }
                continue
            }
            applyAIProcessingChoice(choice, for: feature)
            let tab: ModelFeatureTab? = switch feature {
            case .postProcessing: .postProcessing
            case .meetingSummary: .meetingSummary
            case .context: nil
            }
            if let tab, takeModelPopoverTurnOn(tab, modelID: model.id) {
                setAIProcessingFeatureEnabled(true, for: feature)
            }
        }
    }

    @MainActor
    func cancelPendingLocalAISelection(
        for feature: AIProcessingFeature
    ) {
        setPendingLocalAIModelID(nil, for: feature)
    }

    @MainActor
    func cancelLocalAIInstall(_ model: LocalAIModel) {
        guard localAIWorkflow.cancelInstall(model) else { return }
        clearPendingLocalAISelections(forModelID: model.id)
        // A cancelled update of a replaced model is forgotten (#917).
        localAIReplacementsInProgress.removeValue(forKey: model.id)
    }

    @MainActor
    private func normalizedAIProcessingChoice(
        _ choice: AIProcessingBackendChoice,
        for feature: AIProcessingFeature
    ) -> AIProcessingBackendChoice? {
        guard isAIProcessingChoiceCompatible(choice, for: feature) else {
            return nil
        }
        switch choice {
        case .cloud:
            return choice
        case .localAI(let modelID):
            guard let selectedModel = LocalAIModelCatalog.model(id: modelID) else {
                return nil
            }
            let availability = dependencies.localAI.processingAvailability()
            guard availability.isModelSupported(selectedModel) else {
                return nil
            }
            // A selected model that is not ready (partly downloaded, corrupt,
            // or being replaced) keeps the user's choice; the caller turns the
            // feature off until it is ready instead of switching to another
            // installed model.
            return localAIInstallState(for: selectedModel).status.isUsable ? choice : nil
        }
    }

    @MainActor
    private func normalizeAIProcessingChoices() {
        guard localAIWorkflow.state.hasCompletedInitialStatusRefresh else { return }
        moveSettingsOffMissingReplacedLocalAIModels()
        for feature in AIProcessingFeature.allCases {
            let current = currentAIProcessingChoice(for: feature)
            guard isAIProcessingChoiceCompatible(current, for: feature) else {
                setAIProcessingFeatureEnabled(false, for: feature)
                if feature == .context { updateContextModelCapabilityWarning() }
                continue
            }
            if feature == .context { updateContextModelCapabilityWarning() }
            if let normalized = normalizedAIProcessingChoice(
                current,
                for: feature
            ) {
                if normalized != current {
                    applyAIProcessingChoice(normalized, for: feature)
                }
                continue
            }

            if current.isLocal {
                setAIProcessingFeatureEnabled(false, for: feature)
                continue
            }

            let rememberedCloudModel = resolvedCloudModelID(for: feature)
            applyAIProcessingChoice(
                .cloud(modelID: rememberedCloudModel),
                for: feature
            )
            setAIProcessingFeatureEnabled(false, for: feature)
        }
    }

    @MainActor
    func deleteLocalAIModel(_ model: LocalAIModel) {
        guard localAIWorkflow.deleteModel(model) else { return }
        clearPendingLocalAISelections(forModelID: model.id)
        clearFallbacks(usingLocalModelID: model.id)
    }

    /// A fallback can't run on a deleted local model, so it becomes None.
    /// It is no longer the person's pick either, so the fallback follows
    /// the primary again on its next change.
    private func clearFallbacks(usingLocalModelID modelID: String) {
        let deleted = AIProcessingFallbackChoice.localAI(modelID: modelID)
        let cleared = AIProcessingFallbackState(choice: .none, isUserSelected: false)
        if postProcessingFallbackChoice == deleted {
            postProcessingFallbackState = cleared
        }
        if meetingSummaryFallbackChoice == deleted {
            meetingSummaryFallbackState = cleared
        }
        // A cloud primary gets its default cloud fallback back right away.
        reconcileFallbackState(for: .postProcessing)
        reconcileFallbackState(for: .meetingSummary)
    }

    private func removeAudioDeviceObservers() {
        let notificationCenter = NotificationCenter.default
        for observer in audioDeviceObservers {
            notificationCenter.removeObserver(observer)
        }
        audioDeviceObservers.removeAll()

        if let defaultInputDeviceListener, var defaultInputDeviceListenerAddress {
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &defaultInputDeviceListenerAddress,
                DispatchQueue.main,
                defaultInputDeviceListener
            )
        }
        defaultInputDeviceListener = nil
        defaultInputDeviceListenerAddress = nil
    }

    private static func storedAPIKey(_ load: CredentialStore.LoadResult) -> String {
        if let storedKey = load.value, !storedKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return storedKey
        }
        return ""
    }

    private func persistAPIKey(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCredential(prefix: "Unable to save API key") {
            if trimmed.isEmpty {
                try deleteAPIKeyUnlessUnread(account: apiKeyStorageKey)
            } else {
                try credentialStore.save(trimmed, account: apiKeyStorageKey)
                unreadableAPIKeyAccounts.remove(apiKeyStorageKey)
            }
        }
    }

    /// A key the Keychain couldn't return at launch still exists there.
    /// Clearing the empty field mustn't delete it; a new key replaces it.
    private func deleteAPIKeyUnlessUnread(account: String) throws {
        guard !unreadableAPIKeyAccounts.contains(account) else { return }
        try credentialStore.delete(account: account)
    }

    private func persistCredential(
        prefix: String,
        _ operation: () throws -> Void
    ) {
        do {
            try operation()
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(
                prefix: localizedCatalogString(prefix),
                providerDetail: error.localizedDescription
            )
        }
    }

    static let defaultAPIBaseURL = CloudProviderURL.defaultBaseURL

    private struct StoredShortcutConfiguration {
        let hold: ShortcutBinding
        let toggle: ShortcutBinding
        let copyAgain: ShortcutBinding
        let didUpdateHoldStoredValue: Bool
        let didUpdateToggleStoredValue: Bool
        let didUpdateCopyAgainStoredValue: Bool
    }

    private struct StoredOptionalShortcut {
        let binding: ShortcutBinding?
        let didUpdateStoredValue: Bool
    }

    private struct StoredShortcutLoadResult {
        let binding: ShortcutBinding?
        let hadStoredValue: Bool
        let didNormalize: Bool
    }

    private static func loadStoredAPIBaseURL(
        account: String,
        credentialStore: CredentialStore
    ) -> String {
        if let stored = credentialStore.load(account: account), !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return stored
        }
        return defaultAPIBaseURL
    }

    private static func loadStoredContextModel(key: String) -> String {
        guard let stored = UserDefaults.standard.string(forKey: key) else {
            return defaultContextModel
        }

        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == deprecatedDefaultContextModel {
            UserDefaults.standard.set(defaultContextModel, forKey: key)
            return defaultContextModel
        }

        return trimmed.isEmpty ? defaultContextModel : trimmed
    }

    private static func loadShortcutConfiguration(
        holdKey: String,
        toggleKey: String,
        copyAgainKey: String
    ) -> StoredShortcutConfiguration {
        let legacyPreset = ShortcutPreset(
            rawValue: UserDefaults.standard.string(forKey: "hotkey_option") ?? ShortcutPreset.fnKey.rawValue
        ) ?? .fnKey
        let hold = legacyPreset.binding
        let toggle = hold.withAddedModifiers(.command)
        let storedHold = loadShortcut(forKey: holdKey)
        let storedToggle = loadShortcut(forKey: toggleKey)
        let storedCopyAgain = loadShortcut(forKey: copyAgainKey)
        return StoredShortcutConfiguration(
            hold: storedHold.binding ?? hold,
            toggle: storedToggle.binding ?? toggle,
            copyAgain: storedCopyAgain.binding ?? .disabled,
            didUpdateHoldStoredValue: storedHold.binding == nil || storedHold.didNormalize,
            didUpdateToggleStoredValue: storedToggle.binding == nil || storedToggle.didNormalize,
            didUpdateCopyAgainStoredValue: storedCopyAgain.didNormalize
        )
    }

    private static func loadShortcut(forKey key: String) -> StoredShortcutLoadResult {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return StoredShortcutLoadResult(binding: nil, hadStoredValue: false, didNormalize: false)
        }
        guard let decoded = try? JSONDecoder().decode(ShortcutBinding.self, from: data) else {
            return StoredShortcutLoadResult(binding: nil, hadStoredValue: true, didNormalize: false)
        }
        let normalized = decoded.normalizedForStorageMigration()
        return StoredShortcutLoadResult(
            binding: normalized,
            hadStoredValue: true,
            didNormalize: normalized != decoded
        )
    }

    private static func initialRecordingCancelShortcut(
        stored: ShortcutBinding?,
        hold: ShortcutBinding,
        toggle: ShortcutBinding
    ) -> ShortcutBinding {
        if let stored {
            return stored
        }
        if defaultRecordingCancelOverlaps(hold) || defaultRecordingCancelOverlaps(toggle) {
            return .disabled
        }
        return .defaultRecordingCancel
    }

    private static func defaultRecordingCancelOverlaps(_ binding: ShortcutBinding) -> Bool {
        guard !binding.isDisabled else { return false }
        guard binding.kind == .key else { return false }
        return binding.keyCode == ShortcutBinding.defaultRecordingCancel.keyCode
    }

    private static func loadSavedCustomShortcut(
        forKey key: String,
        fallback: ShortcutBinding?
    ) -> StoredOptionalShortcut {
        let stored = loadShortcut(forKey: key)
        if let binding = stored.binding {
            return StoredOptionalShortcut(binding: binding, didUpdateStoredValue: stored.didNormalize)
        }

        return StoredOptionalShortcut(
            binding: fallback,
            didUpdateStoredValue: stored.hadStoredValue || fallback != nil
        )
    }

    static func normalizedContextScreenshotMaxDimension(_ value: Int) -> Int {
        contextScreenshotDimensionOptions.contains(value)
            ? value
            : defaultContextScreenshotMaxDimension
    }

    static func makeAIProcessingBackendExecutor(
        choice: AIProcessingBackendChoice,
        apiKey: String,
        baseURL: String,
        localServerManager: LocalAIServerManager,
        localAIAvailability: LocalAIProcessingAvailability
    ) -> AIProcessingBackendExecutor {
        AIProcessingBackendExecutor(
            choice: choice,
            cloudBaseURL: baseURL,
            cloudAPIKey: apiKey,
            localServerManager: localServerManager,
            localAIAvailability: localAIAvailability
        )
    }

    func makeAIProcessingBackendExecutor(
        choice: AIProcessingBackendChoice
    ) -> AIProcessingBackendExecutor {
        Self.makeAIProcessingBackendExecutor(
            choice: choice,
            apiKey: apiKey,
            baseURL: apiBaseURL,
            localServerManager: localAIServerManager,
            localAIAvailability: dependencies.localAI.processingAvailability()
        )
    }

    @MainActor
    private func meetingSummaryGeneratorConfiguration()
        -> MeetingSummaryGeneratorConfiguration
    {
        MeetingSummaryGeneratorConfiguration(
            backendExecutor: makeAIProcessingBackendExecutor(
                choice: meetingSummaryBackendChoice
            ),
            fallbackExecutor: makeAIProcessingFallbackExecutor(
                meetingSummaryFallbackState,
                primary: meetingSummaryBackendChoice
            )
        )
    }

    /// A separate executor for the fallback on its own backend, or nil when
    /// there is no fallback or it is the primary itself (#580).
    ///
    /// This is the privacy guarantee: a local primary gets a cloud fallback
    /// only with the consent recorded when the person picked it for a local
    /// primary, whatever the stored choice says.
    static func makeAIProcessingFallbackExecutor(
        _ fallback: AIProcessingFallbackState,
        primary: AIProcessingBackendChoice,
        apiKey: String,
        baseURL: String,
        localServerManager: LocalAIServerManager,
        localAIAvailability: LocalAIProcessingAvailability
    ) -> AIProcessingBackendExecutor? {
        guard fallback.choice.mayRun(
                  for: primary,
                  cloudConsent: fallback.cloudConsent,
                  apiBaseURL: baseURL
              ),
              let choice = fallback.choice.backendChoice else {
            return nil
        }
        return makeAIProcessingBackendExecutor(
            choice: choice,
            apiKey: apiKey,
            baseURL: baseURL,
            localServerManager: localServerManager,
            localAIAvailability: localAIAvailability
        )
    }

    @MainActor
    func makeAIProcessingFallbackExecutor(
        _ fallback: AIProcessingFallbackState,
        primary: AIProcessingBackendChoice
    ) -> AIProcessingBackendExecutor? {
        Self.makeAIProcessingFallbackExecutor(
            downloadedFallbackState(fallback),
            primary: primary,
            apiKey: apiKey,
            baseURL: apiBaseURL,
            localServerManager: localAIServerManager,
            localAIAvailability: dependencies.localAI.processingAvailability()
        )
    }

    /// A local fallback picked before its download finished runs only once
    /// downloaded; until then the primary has no fallback.
    /// Reads the cached install state; checking the files would hash
    /// gigabytes on every dictation.
    @MainActor
    func downloadedFallbackState(_ state: AIProcessingFallbackState) -> AIProcessingFallbackState {
        guard case .localAI(let modelID) = state.choice,
              let model = LocalAIModelCatalog.model(id: modelID),
              !localAIInstallState(for: model).status.isUsable else {
            return state
        }
        return AIProcessingFallbackState(choice: .none, isUserSelected: state.isUserSelected)
    }

    static func makePostProcessingService(
        choice: AIProcessingBackendChoice,
        apiKey: String,
        baseURL: String,
        fallback: AIProcessingFallbackState,
        instructionExecutionGuardEnabled: Bool,
        localServerManager: LocalAIServerManager,
        localAIAvailability: LocalAIProcessingAvailability
    ) -> PostProcessingService {
        PostProcessingService(
            backendExecutor: makeAIProcessingBackendExecutor(
                choice: choice,
                apiKey: apiKey,
                baseURL: baseURL,
                localServerManager: localServerManager,
                localAIAvailability: localAIAvailability
            ),
            fallbackExecutor: makeAIProcessingFallbackExecutor(
                fallback,
                primary: choice,
                apiKey: apiKey,
                baseURL: baseURL,
                localServerManager: localServerManager,
                localAIAvailability: localAIAvailability
            ),
            instructionExecutionGuardEnabled: instructionExecutionGuardEnabled,
            transport: postProcessingTransport
        )
    }

    @MainActor
    func makePostProcessingService(
        choice: AIProcessingBackendChoice? = nil
    ) -> PostProcessingService {
        Self.makePostProcessingService(
            choice: choice ?? postProcessingBackendChoice,
            apiKey: apiKey,
            baseURL: apiBaseURL,
            fallback: downloadedFallbackState(postProcessingFallbackState),
            instructionExecutionGuardEnabled: instructionExecutionGuardEnabled,
            localServerManager: localAIServerManager,
            localAIAvailability: dependencies.localAI.processingAvailability()
        )
    }

    static func makeAppContextService(
        choice: AIProcessingBackendChoice,
        apiKey: String,
        baseURL: String,
        customContextPrompt: String,
        contextScreenshotMaxDimension: Int,
        desktopScreenshotFallbackEnabled: Bool,
        localServerManager: LocalAIServerManager,
        localAIAvailability: LocalAIProcessingAvailability
    ) -> AppContextService {
        AppContextService(
            backendExecutor: makeAIProcessingBackendExecutor(
                choice: choice,
                apiKey: apiKey,
                baseURL: baseURL,
                localServerManager: localServerManager,
                localAIAvailability: localAIAvailability
            ),
            customContextPrompt: customContextPrompt,
            contextModel: choice.modelID,
            screenshotMaxDimension: CGFloat(
                normalizedContextScreenshotMaxDimension(
                    contextScreenshotMaxDimension
                )
            ),
            desktopScreenshotFallbackEnabled: desktopScreenshotFallbackEnabled
        )
    }

    func makeAppContextService(
        choice: AIProcessingBackendChoice? = nil
    ) -> AppContextService {
        Self.makeAppContextService(
            choice: choice ?? contextBackendChoice,
            apiKey: apiKey,
            baseURL: apiBaseURL,
            customContextPrompt: customContextPrompt,
            contextScreenshotMaxDimension: contextScreenshotMaxDimension,
            desktopScreenshotFallbackEnabled: desktopScreenshotFallbackEnabled,
            localServerManager: localAIServerManager,
            localAIAvailability: dependencies.localAI.processingAvailability()
        )
    }

    private func rebuildContextService() {
        contextService = makeAppContextService()
    }

    private func persistAPIBaseURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCredential(prefix: "Unable to save API base URL") {
            if trimmed.isEmpty || trimmed == Self.defaultAPIBaseURL {
                try credentialStore.delete(account: apiBaseURLStorageKey)
            } else {
                try credentialStore.save(trimmed, account: apiBaseURLStorageKey)
            }
        }
    }

    private func persistOptionalAPIValue(_ value: String, account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        persistCredential(prefix: "Unable to save the provider value") {
            if trimmed.isEmpty {
                try deleteAPIKeyUnlessUnread(account: account)
            } else {
                try credentialStore.save(trimmed, account: account)
                unreadableAPIKeyAccounts.remove(account)
            }
        }
    }

    private static func loadOptionalStoredAPIValue(
        account: String,
        credentialStore: CredentialStore
    ) -> String {
        let stored = credentialStore.load(account: account) ?? ""
        return stored.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func loadStringSet(forKey key: String) -> Set<String> {
        guard let data = UserDefaults.standard.data(forKey: key),
              let values = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(values)
    }

    private static func saveStringSet(_ values: Set<String>, forKey key: String) {
        let sorted = values.sorted()
        if sorted.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        if let data = try? JSONEncoder().encode(sorted) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    private var resolvedTranscriptionBaseURL: String {
        let trimmed = transcriptionAPIURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? apiBaseURL : trimmed
    }

    private var resolvedTranscriptionAPIKey: String {
        let trimmed = transcriptionAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty else { return trimmed }
        // An empty field means "use the API key", but a transcription key
        // the Keychain couldn't return is not empty: sending the main key
        // to the transcription host instead would leak it to that host.
        if unreadableAPIKeyAccounts.contains(transcriptionAPIKeyStorageKey) { return "" }
        return apiKey
    }

    private enum GoogleCalendarHealthError: LocalizedError {
        case needsReconnect

        var errorDescription: String? {
            switch self {
            case .needsReconnect:
                return localizedCatalogString("Google Calendar needs reconnecting.")
            }
        }
    }

    private static func googleCalendarReconnectMessage() -> String {
        localizedCatalogString("Google Calendar needs reconnecting. Reconnect to restore meeting reminders and calendar-based note titles.")
    }

    static func isGoogleCalendarReconnectError(_ error: Error) -> Bool {
        if error is GoogleCalendarHealthError { return true }
        guard let oauthError = error as? GoogleCalendarAuthService.OAuthError else { return false }
        switch oauthError {
        case .missingRefreshToken:
            return true
        case .requestFailed:
            return false
        case .response(let code, _):
            return code == "invalid_grant"
        }
    }

    private func validGoogleCalendarToken(accountKey: String, allowsAuthenticationUI: Bool = true) async throws -> GoogleCalendarOAuthToken? {
        // Read before the token, so a sign-in that lands while it loads makes
        // this token out of date.
        let generation = await MainActor.run { googleAccountGenerations[accountKey, default: 0] }
        guard let token = try Self.googleCalendarTokenLoader(accountKey, allowsAuthenticationUI) else { return nil }
        guard token.needsRefresh else { return token }
        let oauthConfiguration = await MainActor.run { googleCalendarOAuthConfiguration }
        guard let refreshed = try await Self.googleCalendarTokenRefresher(token, oauthConfiguration) else { return nil }
        // The account may have been disconnected, signed in again, or filed
        // under its address since; saving then would bring back a Keychain
        // item nothing reads, or replace a newer token (#929). Checked and
        // saved in one go on the main actor, where those changes happen.
        try await MainActor.run {
            guard googleAccount(accountKey) != nil,
                  googleAccountGenerations[accountKey, default: 0] == generation else {
                throw CancellationError()
            }
            try Self.googleCalendarRefreshedTokenSaver(refreshed, accountKey, allowsAuthenticationUI)
        }
        return refreshed
    }

    /// `reusingGoogleEvents`: only Apple Calendar changed, so Google events
    /// from the last complete refresh are reused when they still fit. An
    /// account that can't be read leaves its reminders as they are (#929).
    func fetchCalendarRecordingReminderEvents(
        timeMin: Date,
        timeMax: Date,
        reusingGoogleEvents: Bool = false
    ) async throws -> CalendarReminderEvents {
        let (accounts, appleIDs) = await MainActor.run {
            (googleCalendarAccounts.filter { !$0.selectedCalendarIDs.isEmpty }, readableAppleCalendarIDs)
        }
        var google: [GoogleAccountEventsResult] = []
        for account in accounts {
            let accountKey = account.id
            let reused = !reusingGoogleEvents ? nil : await MainActor.run { () -> [CalendarEvent]? in
                googleReminderEventsCaches[accountKey]?.events(
                    from: timeMin,
                    to: timeMax,
                    now: Date(),
                    maxAge: googleReminderReuseSpan,
                    accountEmail: accountKey,
                    calendarIDs: account.selectedCalendarIDs
                )
            }
            let result: Result<[CalendarEvent], Error>
            var failedCalendarIDs = Set<String>()
            var isStandIn = false
            if let reused {
                result = .success(reused)
            } else {
                do {
                    let fetched = try await fetchGoogleCalendarReminderEvents(accountKey: accountKey, timeMin: timeMin, timeMax: timeMax)
                    result = .success(fetched.events)
                    failedCalendarIDs = fetched.failedCalendarIDs
                } catch {
                    // Offline, the last complete Google events stand in, so
                    // an Apple Calendar change still reaches the reminders
                    // instead of the whole refresh failing (#491).
                    // They must cover the whole window: a Google meeting
                    // past what was saved would otherwise lose its reminder.
                    // Saved events reach a day past the window for this.
                    let standIn = GoogleCalendarFetchFailure.of(error, isOnline: Self.googleCalendarNetworkIsOnline) != .offline
                        ? nil
                        : await MainActor.run { () -> [CalendarEvent]? in
                            googleReminderEventsCaches[accountKey]?.events(
                                from: timeMin,
                                to: timeMax,
                                now: Date(),
                                maxAge: .infinity,
                                accountEmail: accountKey,
                                calendarIDs: account.selectedCalendarIDs
                            )
                        }
                    result = standIn.map { .success($0) } ?? .failure(error)
                    isStandIn = standIn != nil
                }
            }
            var accountResult = GoogleAccountEventsResult(
                accountKey: accountKey,
                selectedCalendarIDs: account.selectedCalendarIDs,
                result: result,
                failedCalendarIDs: failedCalendarIDs,
                needsReconnect: false
            )
            accountResult.isStandIn = isStandIn
            google.append(accountResult)
        }
        let apple: [CalendarEvent]? = appleIDs.isEmpty
            ? nil
            : await MainActor.run {
                let events = appleCalendarService.events(calendarIDs: appleIDs, from: timeMin, to: timeMax)
                if AppleCalendarService.authorization() == .granted {
                    markAppleCalendarChecked()
                }
                return events
            }
        // Nothing could be read: the selected calendars keep their
        // reminders, and calendars no longer connected or selected let go
        // of theirs (#929).
        guard let combined = try? CalendarEventCollection.combine(google: google, apple: apple) else {
            return CalendarReminderEvents(events: [], keptCalendarIDs: Set(google.flatMap(\.selectedCalendarIDs)))
        }
        return CalendarReminderEvents(events: combined.events, keptCalendarIDs: combined.failedGoogleCalendarIDs)
    }

    /// How far past the reminder window Google events are saved, so they
    /// can stand in while offline.
    private static let googleReminderOfflineStandInSpan: TimeInterval = 24 * 60 * 60

    /// How long Google events stay reusable: one refresh interval.
    @MainActor
    private var googleReminderReuseSpan: TimeInterval {
        TimeInterval(CalendarRecordingReminderScheduler.normalizedRefreshIntervalMinutes(calendarRecordingReminderRefreshIntervalMinutes) * 60)
    }

    /// The account's events, and the selected calendars that couldn't be
    /// read while the others were.
    private func fetchGoogleCalendarReminderEvents(accountKey: String, timeMin: Date, timeMax: Date) async throws -> (events: [CalendarEvent], failedCalendarIDs: Set<String>) {
        // Read with the account's generation when the fetch starts: a
        // reconnect or disconnect during the fetch must not save its events.
        let (selectedCalendarIDs, reuseSpan, connectionGeneration) = await MainActor.run {
            (
                googleAccount(accountKey)?.selectedCalendarIDs ?? [],
                googleReminderReuseSpan,
                googleAccountGenerations[accountKey, default: 0]
            )
        }
        // Past the window, so a reuse during the next interval still covers
        // its later window, and offline the saved events can stand in for
        // about a day (#491).
        let fetchMax = timeMax.addingTimeInterval(reuseSpan + Self.googleReminderOfflineStandInSpan)
        guard !selectedCalendarIDs.isEmpty else { return ([], []) }
        let token: GoogleCalendarOAuthToken
        do {
            guard let loadedToken = try await validGoogleCalendarToken(accountKey: accountKey) else {
                await MainActor.run {
                    guard connectionGeneration == googleAccountGenerations[accountKey, default: 0] else { return }
                    googleReminderEventsCaches[accountKey] = nil
                    googleRemindersAwaitNetworkKeys.remove(accountKey)
                    markGoogleCalendarNeedsReconnect(
                        accountKey: accountKey,
                        feature: .recordingReminders,
                        message: localizedCatalogString("Google Calendar needs reconnecting. Reconnect to restore meeting reminders.")
                    )
                }
                throw GoogleCalendarHealthError.needsReconnect
            }
            token = loadedToken
        } catch {
            await MainActor.run {
                // A newer sign-in or disconnect owns the account now (#929).
                guard connectionGeneration == googleAccountGenerations[accountKey, default: 0] else { return }
                // Older saved events must not stand in for this newer fetch;
                // a fetch replaced by a newer one leaves them to it, and
                // offline keeps them to stand in until Google answers.
                switch GoogleCalendarFetchFailure.of(error, isOnline: Self.googleCalendarNetworkIsOnline) {
                case .cancelled:
                    break
                case .offline:
                    if connectionGeneration == googleAccountGenerations[accountKey, default: 0] {
                        googleRemindersAwaitNetworkKeys.insert(accountKey)
                    }
                case .failed:
                    googleReminderEventsCaches[accountKey] = nil
                    googleRemindersAwaitNetworkKeys.remove(accountKey)
                }
                if Self.isGoogleCalendarReconnectError(error) {
                    markGoogleCalendarNeedsReconnect(
                        accountKey: accountKey,
                        feature: .recordingReminders,
                        message: localizedCatalogString("Google Calendar needs reconnecting. Reconnect to restore meeting reminders.")
                    )
                } else {
                    recordGoogleCalendarFailure(
                        accountKey: accountKey,
                        error,
                        feature: .recordingReminders,
                        message: localizedCatalogFormat("Unable to refresh Google Calendar reminders: %@", error.localizedDescription)
                    )
                }
            }
            throw error
        }
        let fetchResult = await Self.googleCalendarServiceFactory().fetchEventsWithDiagnostics(
            accessToken: token.accessToken,
            calendarIDs: Array(selectedCalendarIDs),
            timeMin: timeMin,
            timeMax: fetchMax,
            isOnline: Self.googleCalendarNetworkIsOnline
        )
        // A newer refresh replaced this one: nothing to report (#474).
        if fetchResult.failure == .cancelled { throw CancellationError() }
        await MainActor.run {
            guard connectionGeneration == googleAccountGenerations[accountKey, default: 0] else { return }
            if let failure = fetchResult.failure {
                // Older saved events must not stand in for this newer fetch,
                // except offline, where nothing newer was read.
                if failure == .offline {
                    if connectionGeneration == googleAccountGenerations[accountKey, default: 0] {
                        googleRemindersAwaitNetworkKeys.insert(accountKey)
                    }
                } else {
                    googleReminderEventsCaches[accountKey] = nil
                    googleRemindersAwaitNetworkKeys.remove(accountKey)
                }
                recordGoogleCalendarFailure(
                        accountKey: accountKey,
                    failure,
                    feature: .recordingReminders,
                    message: localizedCatalogString("Some Google calendars could not be refreshed. Reminders may be incomplete.")
                )
            } else {
                googleRemindersAwaitNetworkKeys.remove(accountKey)
                markGoogleCalendarHealthy(accountKey: accountKey, feature: .recordingReminders)
                // Complete, so an Apple-only refresh may reuse it.
                if connectionGeneration == googleAccountGenerations[accountKey, default: 0] {
                    googleReminderEventsCaches[accountKey] = GoogleReminderEventsCache(
                        fetchedAt: Date(),
                        timeMin: timeMin,
                        timeMax: fetchMax,
                        accountEmail: accountKey,
                        calendarIDs: selectedCalendarIDs,
                        events: fetchResult.events
                    )
                }
            }
        }
        // Offline, no Google calendar was read: failing lets the caller use
        // saved events in their place, or keep the reminders already
        // scheduled, instead of replacing them with Apple's alone.
        if fetchResult.failure == .offline { throw URLError(.notConnectedToInternet) }
        return (
            fetchResult.events.filter { $0.end > timeMin && $0.start < timeMax },
            Set(fetchResult.failedCalendarIDs)
        )
    }

    @MainActor
    func startCalendarRecordingReminderScheduling() {
        observeAppleCalendarChanges()
        observeNetworkReturn()
        refreshAppleCalendarAuthorization()
        observeAppActivationForCalendarMatches()
        lookUpRecentCalendarMatches()
    }

    @MainActor
    private func stopCalendarRecordingReminderSchedulerIfNeeded() {
        googleRemindersAwaitNetworkKeys.removeAll()
        guard isCalendarRecordingReminderSchedulerActive else { return }
        calendarRecordingReminderScheduler.stop()
        isCalendarRecordingReminderSchedulerActive = false
    }

    private func scheduleCalendarRecordingReminderRefreshFromPropertyChange() {
        Task { @MainActor in
            self.scheduleCalendarRecordingReminderRefresh()
        }
    }

    /// `reusingGoogleEvents`: only Apple Calendar changed, so the refresh
    /// reuses the Google events it already has instead of asking Google.
    @MainActor
    private func scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: Bool = false) {
        guard calendarRecordingRemindersEnabled, hasSelectedCalendarSource else {
            stopCalendarRecordingReminderSchedulerIfNeeded()
            return
        }
        calendarRecordingReminderScheduler.start(
            leadMinutes: calendarRecordingReminderLeadMinutes,
            refreshIntervalMinutes: calendarRecordingReminderRefreshIntervalMinutes,
            reusesCachedEvents: reusingGoogleEvents
        )
        isCalendarRecordingReminderSchedulerActive = true
    }

    /// Records a failed Google request: offline is calm and checked again
    /// when the network returns; a cancelled one (replaced by a newer
    /// refresh) means nothing.
    @MainActor
    private func recordGoogleCalendarFailure(accountKey: String, _ error: Error, feature: GoogleCalendarHealthFeature, message: @autoclosure () -> String) {
        recordGoogleCalendarFailure(
            accountKey: accountKey,
            GoogleCalendarFetchFailure.of(error, isOnline: Self.googleCalendarNetworkIsOnline),
            feature: feature,
            message: message()
        )
    }

    @MainActor
    private func recordGoogleCalendarFailure(accountKey: String, _ failure: GoogleCalendarFetchFailure, feature: GoogleCalendarHealthFeature, message: @autoclosure () -> String) {
        switch failure {
        case .cancelled:
            break
        case .offline:
            markGoogleCalendarOffline(accountKey: accountKey, feature: feature)
            // A dropped connection on a network path that never went down
            // (flaky Wi-Fi) brings no network-return notice, so offline
            // would stay until the next timed refresh. Check once more soon
            // (#491). Only while the monitor runs, so tests never schedule it.
            // A check already running isn't restarted.
            if networkReturnCheck == nil, !hasScheduledOfflineRecheck,
               Self.googleCalendarOfflineRecheckIsEnabled() {
                hasScheduledOfflineRecheck = true
                scheduleGoogleCalendarNetworkRecheck()
            }
        case .failed:
            markGoogleCalendarTemporarilyUnavailable(accountKey: accountKey, feature: feature, message: message())
        }
    }

    /// No network. A reconnect request, or another feature's failure,
    /// already shown stays: it says more than offline.
    @MainActor
    func markGoogleCalendarOffline(accountKey: String, feature: GoogleCalendarHealthFeature) {
        guard let health = googleAccount(accountKey)?.health else { return }
        guard health.status != .needsReconnect,
              !(health.status == .temporaryFailure && health.affectedFeature != feature) else { return }
        updateGoogleAccount(accountKey) { account in
            account.lastErrorMessage = nil
            // Nothing was checked: "Last checked" stays the last real read,
            // and a failed attempt's time isn't one.
            account.health = GoogleCalendarHealth(
                status: .offline,
                checkedAt: health.status == .healthy || health.status == .offline ? health.checkedAt : nil,
                affectedFeature: feature
            )
        }
    }

    @MainActor
    func markGoogleCalendarHealthy(accountKey: String, feature: GoogleCalendarHealthFeature) {
        // Google answered, so a later dropped connection may be rechecked.
        hasScheduledOfflineRecheck = false
        guard let health = googleAccount(accountKey)?.health else { return }
        // Any success clears offline: the network is back.
        if health.status != .healthy,
           health.status != .offline,
           let affectedFeature = health.affectedFeature,
           affectedFeature != feature {
            return
        }
        updateGoogleAccount(accountKey) { account in
            account.lastErrorMessage = nil
            account.health = GoogleCalendarHealth(
                status: .healthy,
                checkedAt: Date(),
                affectedFeature: feature
            )
        }
    }

    @MainActor
    private func markGoogleCalendarNeedsReconnect(accountKey: String, feature: GoogleCalendarHealthFeature, message: String) {
        updateGoogleAccount(accountKey) { account in
            account.lastErrorMessage = message
            account.health = GoogleCalendarHealth(
                status: .needsReconnect,
                checkedAt: Date(),
                message: message,
                affectedFeature: feature
            )
        }
    }

    @MainActor
    func markGoogleCalendarTemporarilyUnavailable(accountKey: String, feature: GoogleCalendarHealthFeature, message: String) {
        updateGoogleAccount(accountKey) { account in
            account.lastErrorMessage = message
            account.health = GoogleCalendarHealth(
                status: .temporaryFailure,
                checkedAt: Date(),
                message: message,
                affectedFeature: feature
            )
        }
    }

    /// Reads every account's calendar list.
    @MainActor
    func loadGoogleCalendars(force: Bool = false) async {
        for accountKey in googleCalendarAccounts.map(\.id) {
            await loadGoogleCalendars(accountKey: accountKey, force: force)
        }
    }

    /// Reads one account's calendar list. A connection from before #929
    /// learns its account here and is filed under it.
    @MainActor
    func loadGoogleCalendars(accountKey: String, force: Bool = false) async {
        guard googleAccount(accountKey) != nil else { return }
        guard force || !busyGoogleAccountKeys.contains(accountKey) else { return }
        busyGoogleAccountKeys.insert(accountKey)
        defer { busyGoogleAccountKeys.remove(accountKey) }
        // A sign-in, re-key, or disconnect during the read moves the
        // generation; the read's result is then out of date (#929).
        let generation = googleAccountGenerations[accountKey, default: 0]
        let isCurrent = { [unowned self] in
            googleAccount(accountKey) != nil && googleAccountGenerations[accountKey, default: 0] == generation
        }
        do {
            guard let token = try await validGoogleCalendarToken(accountKey: accountKey) else {
                guard isCurrent() else { return }
                markGoogleCalendarNeedsReconnect(
                    accountKey: accountKey,
                    feature: .calendarList,
                    message: Self.googleCalendarReconnectMessage()
                )
                return
            }
            let calendars = try await Self.googleCalendarServiceFactory().fetchCalendars(accessToken: token.accessToken)
            guard isCurrent() else { return }
            if accountKey == GoogleCalendarAccountKey.legacy,
               let primaryID = calendars.first(where: \.primary)?.id,
               let newKey = GoogleCalendarAccountKey.make(primaryCalendarID: primaryID) {
                let email = googleAccount(accountKey)?.email ?? token.accountEmail ?? primaryID
                busyGoogleAccountKeys.remove(accountKey)
                try adoptGoogleSignIn(
                    token: token,
                    calendars: calendars,
                    accountKey: newKey,
                    email: email,
                    replacing: GoogleCalendarAccountKey.legacy,
                    isSignIn: false
                )
                return
            }
            availableGoogleCalendarsByAccount[accountKey] = calendars
            markGoogleCalendarHealthy(accountKey: accountKey, feature: .calendarList)
            scheduleCalendarRecordingReminderRefresh()
            lookUpRecentCalendarMatches()
        } catch {
            guard isCurrent() else { return }
            if Self.isGoogleCalendarReconnectError(error) {
                markGoogleCalendarNeedsReconnect(
                    accountKey: accountKey,
                    feature: .calendarList,
                    message: Self.googleCalendarReconnectMessage()
                )
            } else {
                recordGoogleCalendarFailure(
                    accountKey: accountKey,
                    error,
                    feature: .calendarList,
                    message: localizedCatalogFormat("Unable to refresh Google Calendar: %@", error.localizedDescription)
                )
            }
        }
    }

    func makeTranscriptionService() throws -> TranscriptionService {
        try TranscriptionService(
            apiKey: resolvedTranscriptionAPIKey,
            baseURL: resolvedTranscriptionBaseURL,
            useLocalTranscription: useLocalTranscription,
            localWhisperPath: localWhisperPath.isEmpty ? nil : localWhisperPath,
            useLegacyMlxWhisper: useLegacyMlxWhisper,
            transcriptionLanguage: transcriptionLanguage,
            localTranscriptionModel: localTranscriptionModel,
            transcriptionModel: transcriptionModel,
            nativeWhisperExecution: nativeWhisperExecutionSnapshot(
                useLocalTranscription: useLocalTranscription,
                localTranscriptionModel: localTranscriptionModel,
                useLegacyMlxWhisper: useLegacyMlxWhisper
            )
        )
    }

    private func nativeWhisperExecutionSnapshot(
        for choice: TranscriptionBackendChoice
    ) -> NativeWhisperExecutionSnapshot? {
        guard case .nativeWhisper = choice else { return nil }
        return dependencies.nativeWhisper.makeExecutionSnapshot()
    }

    @MainActor
    private func localAITranscriptionExecutionSnapshot(
        for choice: TranscriptionBackendChoice
    ) -> LocalAITranscriptionExecutionSnapshot? {
        guard case .localAI(let modelID) = choice,
              let model = LocalAIModelCatalog.model(id: modelID) else {
            return nil
        }
        return LocalAITranscriptionExecutionSnapshot.live(
            model: model,
            isReady: isLocalAITranscriptionModelUsable(modelID),
            serverManager: localAIServerManager
        )
    }

    /// Native Whisper runs a local transcription: Local AI goes first, and
    /// the native Whisper snapshot exists only when the model isn't Apple
    /// Speech or legacy MLX (`nativeWhisperExecutionSnapshot`), the order
    /// `TranscriptionService.transcribeAudioLocally` takes. One rule for the
    /// stopped-recording and import paths (#799).
    fileprivate static func usesNativeWhisper(
        useLocalTranscription: Bool,
        localAIExecution: LocalAITranscriptionExecutionSnapshot?,
        nativeWhisperExecution: NativeWhisperExecutionSnapshot?
    ) -> Bool {
        useLocalTranscription && localAIExecution == nil && nativeWhisperExecution != nil
    }

    fileprivate static func usesTranscriptionJobStore(
        useLocalTranscription: Bool,
        localAIExecution: LocalAITranscriptionExecutionSnapshot?
    ) -> Bool {
        !useLocalTranscription || localAIExecution != nil
    }

    private func nativeWhisperExecutionSnapshot(
        useLocalTranscription: Bool,
        localTranscriptionModel: TranscriptionModel,
        useLegacyMlxWhisper: Bool
    ) -> NativeWhisperExecutionSnapshot? {
        guard useLocalTranscription,
              !localTranscriptionModel.isAppleSpeech,
              !useLegacyMlxWhisper else {
            return nil
        }
        return dependencies.nativeWhisper.makeExecutionSnapshot()
    }

    private func persistShortcut(_ binding: ShortcutBinding, key: String) {
        let normalizedBinding = binding.normalizedForStorageMigration()
        guard let data = try? JSONEncoder().encode(normalizedBinding) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private func persistOptionalShortcut(_ binding: ShortcutBinding?, key: String) {
        guard let binding else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        persistShortcut(binding, key: key)
    }

    struct SavedAudioFile: Sendable {
        let fileName: String
        let fileURL: URL
    }

    private enum StoppedAudioRecording {
        case transcribable(fileURL: URL, recoverableJournalID: UUID?)
        case recoveredWithoutTranscription(RecoveredRecordingArtifact)
        case preservedForRecovery(recordingID: UUID, message: String)
        case empty
    }

    private enum StoppedRecordingCompletion {
        case transcriptionJob(UUID)
        case audioOnly(UUID)
    }

    enum MCPStopRecordingOutcome {
        case notRecording
        case transcribing
        case savingAudioOnly
    }

    func openHistoryDataFolder() {
        NSWorkspace.shared.open(storageLayout.rootDirectory)
    }

    func openHistoryRecoveryFolder() {
        NSWorkspace.shared.open(
            storageLayout.rootDirectory.appendingPathComponent("Recovery", isDirectory: true)
        )
    }

    @MainActor
    private func applyMeetingSummaryWorkflowEvent(
        _ event: MeetingSummaryWorkflowEvent
    ) {
        switch event {
        case .stateChanged(let state):
            applyMeetingSummaryWorkflowState(state)
        case .itemPersisted(let item):
            guard let index = pipelineHistory.firstIndex(where: {
                $0.id == item.id
            }) else { return }
            pipelineHistory[index] = item
        }
    }

    @MainActor
    private func applyMeetingSummaryWorkflowState(
        _ state: MeetingSummaryWorkflowState
    ) {
        meetingSummaryGeneratingNoteIDs = state.generatingNoteIDs
        #if QUILL_DESIGN_SHOTS
        // The scene's new summary isn't the workflow's, so keep it.
        let keepsSceneCandidate = DesignSceneFixture.active == .summaryCompare
        #else
        let keepsSceneCandidate = false
        #endif
        if !keepsSceneCandidate, meetingSummaryCandidates != state.candidates {
            meetingSummaryCandidates = state.candidates
        }
        for (noteID, generatedAt) in state.unchangedSummaries
        where workflowUnchangedMeetingSummaries[noteID] != generatedAt {
            setUnchangedMeetingSummary(
                .matching(summaryGeneratedAt: generatedAt, at: Date()),
                noteID: noteID
            )
        }
        workflowUnchangedMeetingSummaries = state.unchangedSummaries
    }

    @MainActor
    private func applyTranscriptionRetryWorkflowEvent(
        _ event: TranscriptionRetryWorkflowEvent
    ) {
        switch event {
        case .stateChanged(let state):
            applyTranscriptionRetryWorkflowState(state)

        case .itemPersisted(let item, let effects):
            if let index = pipelineHistory.firstIndex(where: {
                $0.id == item.id
            }) {
                pipelineHistory[index] = item
            }
            if effects.advancesWarningGeneration {
                incrementNoteRetryGeneration(for: item.id)
            }
            if effects.invalidatesMeetingSummary {
                invalidateMeetingSummaryWork(noteID: item.id)
            }

        case .completed(let noteID, let outcome):
            switch outcome {
            case .succeeded(let completion), .fallback(let completion):
                // Also a result that was the same, or one just chosen.
                markNoteAudioUsed(noteID)
                if completion.transcriptUnchanged,
                   let item = pipelineHistory.first(where: { $0.id == noteID }) {
                    setUnchangedRetranscription(
                        .matching(item.displayedTranscript, at: Date()),
                        noteID: noteID
                    )
                }
                if let transcript = completion.interactiveTranscript {
                    copyRetryTranscriptToPasteboardIfNeeded(transcript)
                }
                if let cleanupFailureDescription =
                    completion.cleanupFailureDescription
                {
                    errorMessage = LocalizedUserMessage.providerFailure(
                        prefix: localizedCatalogString(
                            "Unable to finish cloud transcription"
                        ),
                        providerDetail: cleanupFailureDescription
                    )
                }

            case .persistenceFailed(let issue):
                errorMessage = issue.presentation().compactMessage
                // A resume that couldn't save leaves no work running either.
                markStoppedCloudTranscriptions(among: [noteID])

            case .failed(let failure):
                // A failed startup resume leaves the note's stored status
                // alone; show it as stopped instead of still resuming.
                if !failure.historyPersisted {
                    markStoppedCloudTranscriptions(among: [noteID])
                }

            case .stale:
                markStoppedCloudTranscriptions(among: [noteID])

            case .candidateReady:
                // The new transcript is made; it waits to be compared.
                markNoteAudioUsed(noteID)

            case .cancelled:
                break
            }
        }
    }

    /// Stops a transcription the Note Browser started for this note (#689).
    /// Nothing is saved, so the current transcript stays. A cloud job stops
    /// the way one left by an earlier run does: the note offers Retry. A
    /// first cloud transcription resumed at launch stops like any first
    /// transcription instead: the note keeps only its audio (#885).
    @MainActor
    func cancelTranscriptionRetry(item: PipelineHistoryItem) {
        guard canCancelTranscriptionRetry(item) else { return }
        // Read before the cancel: the workflow forgets the startup mark.
        let endsFirstTranscription = cancelEndsFirstTranscription(noteID: item.id)
        transcriptionRetryWorkflow.cancel(noteID: item.id)
        // The same stop a new attempt uses for a running cloud job.
        cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
            historyID: item.id,
            store: cloudTranscriptionJobStore
        )
        // The person stopped it: the saved job must not resume at the next
        // launch (an invalidated session leaves its record on disk).
        try? cloudTranscriptionJobStore.delete(historyID: item.id, session: nil)
        settleCancelledRetry(noteID: item.id, endsFirstTranscription: endsFirstTranscription)
    }

    /// Whether cancelling this note's retry ends a first transcription
    /// (#885): a first cloud transcription resumed at launch, on a note with
    /// no text yet, that isn't waiting behind Recover Again (the recovery
    /// still reads the recording).
    @MainActor
    func cancelEndsFirstTranscription(noteID: UUID) -> Bool {
        guard resumesFirstCloudTranscription(noteID: noteID),
              noteWork(noteID).transcription != .recovering,
              let item = pipelineHistory.first(where: { $0.id == noteID }) else { return false }
        return !TranscriptionRetryWorkflow.hasTranscriptText(item)
    }

    /// What a cancelled retry leaves: an audio-only note for a first
    /// transcription (#885), else a stopped cloud transcription that offers
    /// Retry. A note that couldn't be saved as audio only offers Retry too.
    @MainActor
    func settleCancelledRetry(noteID: UUID, endsFirstTranscription: Bool) {
        if endsFirstTranscription, keepNoteAsAudioOnly(noteID: noteID) { return }
        markStoppedCloudTranscriptions(among: [noteID])
    }

    /// Saves the note with its audio and no transcript, the same as
    /// recording with transcription off (#699), and settles its recording.
    /// False when the note has no audio to keep, or couldn't be saved.
    @MainActor
    @discardableResult
    private func keepNoteAsAudioOnly(noteID: UUID) -> Bool {
        guard let item = pipelineHistory.first(where: { $0.id == noteID }),
              let audioOnly = item.keepingOnlyAudio() else { return false }
        cloudTranscriptionProgressByHistoryID.removeValue(forKey: noteID)
        do {
            let removedStoredFiles = try pipelineHistoryStore.upsert(
                audioOnly,
                maxCount: maxPipelineHistoryCount
            )
            for removedAssets in removedStoredFiles {
                cleanupDeletedPipelineHistoryAssets(removedAssets)
            }
            updatePipelineHistoryItem(audioOnly)
            // The recording is settled; don't offer it again as recovered.
            if let journalRecordingID = audioOnly.audioFileName.flatMap(
                recordingJournalID(forAudioFileName:)
            ) {
                discardRecordingJournalAfterSuccessfulTranscription(
                    recordingID: journalRecordingID
                )
            }
        } catch {
            errorMessage = QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                .presentation().compactMessage
            return false
        }
        return true
    }

    /// The cleanup step runs for this note and the person hasn't stopped it
    /// yet (#699).
    @MainActor
    func canCancelPostProcessing(noteID: UUID) -> Bool {
        postProcessingNoteIDs.contains(noteID)
            && postProcessingStopSwitches[noteID]?.isStopped == false
    }

    /// Stops only the cleanup step (#699). After a transcription, the note
    /// keeps the transcript as it is, recorded as not post-processed, with
    /// no warning. A stopped Retry Post-processing leaves the note as it was.
    @MainActor
    func cancelPostProcessing(noteID: UUID) {
        guard canCancelPostProcessing(noteID: noteID) else { return }
        // The switch isn't published: redraw so ✕ turns into progress.
        objectWillChange.send()
        postProcessingStopSwitches[noteID]?.stop()
    }

    /// The first transcription after recording or import runs for this
    /// note, before its cleanup, and the note and its audio are saved, so
    /// stopping can keep them (#699).
    @MainActor
    func canCancelFirstTranscription(noteID: UUID) -> Bool {
        firstTranscriptionJobID(noteID: noteID) != nil
    }

    @MainActor
    private func firstTranscriptionJobID(noteID: UUID) -> UUID? {
        guard let job = activeTranscriptionJobs.values.first(where: {
                  ($0.liveNoteID ?? $0.id) == noteID
              }),
              !postProcessingNoteIDs.contains(noteID),
              !isRecordingNote(noteID: noteID),
              let item = pipelineHistory.first(where: { $0.id == noteID }),
              item.audioFileName != nil,
              item.rawTranscript.isEmpty,
              item.postProcessedTranscript.isEmpty else { return nil }
        return job.id
    }

    /// Stops the first transcription and keeps the note as audio only, the
    /// same as recording with transcription off (#699): no warning, and no
    /// saved job resumes it at the next launch. Unlike the Esc cancel, the
    /// note and its audio stay.
    @MainActor
    func cancelFirstTranscription(noteID: UUID) {
        guard let jobID = firstTranscriptionJobID(noteID: noteID),
              let job = activeTranscriptionJobs[jobID],
              pipelineHistory.first(where: { $0.id == noteID })?.keepingOnlyAudio() != nil else { return }
        job.task?.cancel()
        // The same stop a retry uses for a running cloud or Local AI job,
        // and the saved job must not resume at the next launch.
        cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
            historyID: noteID,
            store: cloudTranscriptionJobStore
        )
        try? cloudTranscriptionJobStore.delete(historyID: noteID, session: nil)
        keepNoteAsAudioOnly(noteID: noteID)
        if foregroundTranscriptionJobID == jobID, !isRecording {
            dismissTranscribingOverlay(resetOverlayOwner: true)
        }
        // The cancelled task finishes its job too; finishing here keeps the
        // note from showing work while that task winds down.
        finishTranscriptionJob(jobID)
    }

    /// The transcription workflow runs for this note and hasn't reached
    /// post-processing, which has its own Cancel (#699).
    /// Retry Post-processing alone isn't a transcription.
    @MainActor
    func canCancelTranscriptionRetry(_ item: PipelineHistoryItem) -> Bool {
        transcriptionRetryWorkflowItemIDs.contains(item.id) && !postProcessingNoteIDs.contains(item.id)
    }

    /// Whether a cloud-transcribing note has stopped with no work running
    /// for it, so the Note Browser offers Retry instead of a spinner.
    @MainActor
    func isCloudTranscriptionStopped(_ item: PipelineHistoryItem) -> Bool {
        stoppedCloudTranscriptionIDs.contains(item.id)
            && item.machineStatus == .cloudTranscribing
            && !retryingItemIDs.contains(item.id)
    }

    @MainActor
    private func markStoppedCloudTranscriptions(among ids: Set<UUID>) {
        let stopped = ids.filter { id in
            !retryingItemIDs.contains(id)
                && cloudTranscriptionHistoryCoordinator.activeSession(historyID: id) == nil
                && pipelineHistory.first(where: { $0.id == id })?.machineStatus
                    == .cloudTranscribing
        }
        guard !stopped.isSubset(of: stoppedCloudTranscriptionIDs) else { return }
        stoppedCloudTranscriptionIDs.formUnion(stopped)
        // No work runs for them: the Note Browser offers Retry instead.
        for noteID in stopped { noteFirstTranscriptionEnded(noteID: noteID) }
    }

    @MainActor
    private func applyTranscriptionRetryWorkflowState(
        _ state: TranscriptionRetryWorkflowState
    ) {
        // Build each published value first and assign it once. Removing and
        // re-adding in place publishes an intermediate value in which a note
        // that is still retrying looks idle, which made its loading layer blink.
        let retryingBefore = retryingItemIDs
        let progressBefore = cloudTranscriptionProgressByHistoryID
        var retryingIDs = retryingItemIDs
        retryingIDs.subtract(transcriptionRetryWorkflowItemIDs)
        retryingIDs.formUnion(state.retryingNoteIDs)
        if retryingIDs != retryingItemIDs {
            retryingItemIDs = retryingIDs
        }
        transcriptionRetryWorkflowItemIDs = state.retryingNoteIDs

        var progressByHistoryID = cloudTranscriptionProgressByHistoryID
        for noteID in transcriptionRetryWorkflowProgressIDs {
            progressByHistoryID.removeValue(forKey: noteID)
        }
        progressByHistoryID.merge(
            state.progressByNoteID,
            uniquingKeysWith: { _, workflowProgress in workflowProgress }
        )
        if progressByHistoryID != cloudTranscriptionProgressByHistoryID {
            cloudTranscriptionProgressByHistoryID = progressByHistoryID
        }
        transcriptionRetryWorkflowProgressIDs = Set(
            state.progressByNoteID.keys
        )
        startupResumeRetryNoteIDs = state.startupResumeNoteIDs
        noteRetriesChanged(from: retryingBefore, progressBefore: progressBefore)

        var candidates: [UUID: String] = [:]
        for noteID in state.candidateNoteIDs {
            candidates[noteID] = transcriptionRetryWorkflow.candidateTranscript(noteID: noteID)
        }
        if candidates != transcriptionCandidates {
            transcriptionCandidates = candidates
        }
    }

    @MainActor
    private func applyHistoryWorkflowEvent(
        _ event: HistoryWorkflowEvent
    ) {
        switch event {
        case .stateChanged(let state):
            applyHistoryWorkflowState(state)
        case .installRuntime(let replacement):
            applyHistoryRuntimeReplacement(replacement)
        case .failed(let failure):
            applyHistoryWorkflowFailure(failure)
        case .performPostAction(let postAction):
            if postAction == .openRecovery {
                openHistoryRecoverySettings()
            }
        }
    }

    @MainActor
    private func applyHistoryWorkflowState(
        _ state: HistoryWorkflowState
    ) {
        historyArchiveSafety = state.archiveSafety
        isHistoryArchiveTransitioning = state.archiveActivity != .idle
        historyRecoverySnapshots = state.snapshots
        historyRecoveryInspections = state.inspections
        historyRecoveryInspectionSnapshotID = state.inspectionSnapshotID
        isHistoryRecoveryOperationInProgress =
            state.recoveryOperation != .idle
        historyRecoveryOperationMessage = recoveryOperationMessage(
            for: state.recoveryOperation
        )
        historyRecoveryImportResult = state.importResult
        isHistoryUnavailable = state.isHistoryUnavailable
        historyPersistenceWarning = state.showsPersistenceWarning
            ? QuillUserIssueRecord(code: .historyPersistenceUnavailable)
            : nil
    }

    @MainActor
    private func applyHistoryRuntimeReplacement(
        _ replacement: HistoryRuntimeReplacement
    ) {
        switch replacement {
        case .fresh(let runtime):
            transcriptionRetryWorkflow.forgetAll()
            pipelineHistoryStore = runtime.historyStore
            recordingJournalStore = runtime.recordingJournalStore
            cloudTranscriptionJobStore = runtime.cloudTranscriptionJobStore
            pipelineHistory = []
            recentlyDeletedNotes = []
            dismissedNoticesByNoteID = [:]
            unchangedRetranscriptions = [:]
            noticeDismissalsByNoteID = [:]
            unchangedMeetingSummaries = [:]
            workflowUnchangedMeetingSummaries = [:]
            retryingItemIDs = []
            pendingAudioImportJobIDs = []
            cloudTranscriptionProgressByHistoryID = [:]
            nativeWhisperFirstTranscriptionRuns = [:]
            nativeWhisperFirstTranscriptionPercents = [:]
            for key in noteWorkBoard.works.keys { noteWorkBoard.forget(key) }
            meetingSummaryWorkflow.forgetAll()
            forgetMeetingSummarySourceFingerprints()
            forgetAllWarningBannerState()
        case .recovered(let historyStore, let history):
            pipelineHistoryStore = historyStore
            applyLoadedHistory(history)
            // Restored notes can still say cloud-transcribing with no work
            // running for them; show those as stopped, as launch does (#432).
            markStoppedCloudTranscriptions(among: Set(
                history.filter { $0.machineStatus == .cloudTranscribing }.map(\.id)
            ))
        }
    }

    @MainActor
    private func recoveryOperationMessage(
        for operation: HistoryRecoveryWorkflowOperation
    ) -> String? {
        switch operation {
        case .idle:
            return nil
        case .importing:
            return localizedCatalogString("Recovering history…")
        case .cancellingScheduledDeletion:
            return localizedCatalogString("Cancelling scheduled deletion…")
        case .deletingSnapshot:
            return localizedCatalogString("Deleting recovery snapshot…")
        }
    }

    @MainActor
    private func applyHistoryWorkflowFailure(
        _ failure: HistoryWorkflowFailure
    ) {
        switch failure {
        case .historyUnavailable,
             .archiveTransitionFailed,
             .freshStoreVerificationFailed:
            errorMessage = historyUnavailableMessage
        case .recoveryImportFailed,
             .activeStoreReopenFailed:
            errorMessage = localizedCatalogString(
                "History recovery could not be completed."
            )
        case .snapshotOperationFailed:
            errorMessage = localizedCatalogString(
                "Recovery snapshot operation could not be completed."
            )
        case .inspectionFailed:
            break
        }
    }

    @MainActor
    private func historyWorkflowAdmissionContext()
        -> HistoryWorkflowAdmissionContext {
        HistoryWorkflowAdmissionContext(
            isRecording: isRecording,
            isTranscribing: isTranscribing,
            hasRetryWork: !retryingItemIDs.isEmpty
                || !recoveringRecordingIDs.isEmpty,
            hasActiveTranscriptionJobs: !activeTranscriptionJobs.isEmpty,
            hasPendingAudioImports: !pendingAudioImportJobIDs.isEmpty,
            hasCloudHistoryWork:
                cloudTranscriptionHistoryCoordinator.hasActiveWork,
            hasMeetingSummaryWork:
                !meetingSummaryGeneratingNoteIDs.isEmpty,
            hasActiveRecordingJournal:
                activeRecordingID != nil
                    || activeSegmentedJournalController != nil,
            hasPendingRecordingFinalization:
                pendingRecordingJournalFinalizationCount != 0,
            hasPendingRecordingStart: pendingRecordingStartCount != 0,
            hasPendingAudioOnlyStops: !pendingAudioOnlyStopIDs.isEmpty
        )
    }

    @MainActor
    func openHistoryRecoverySettings() {
        refreshHistoryRecoverySnapshots()
        guard !historyRecoverySnapshots.isEmpty else { return }
        selectedSettingsTab = .recovery
        beginHistoryRecoveryInspection()
        NotificationCenter.default.post(name: .showSettings, object: nil)
    }

    @MainActor
    func refreshHistoryRecoverySnapshots() {
        historyWorkflow.refreshSnapshots()
    }

    @MainActor
    func beginHistoryRecoveryInspection() {
        historyWorkflow.beginInspection(activeHistory: storedHistory)
    }

    @MainActor
    func ensureHistoryRecoveryInspection() {
        historyWorkflow.ensureInspection(activeHistory: storedHistory)
    }

    @MainActor
    @discardableResult
    func retryHistoryRecoveryInspection(id: UUID) -> Bool {
        historyWorkflow.retryInspection(
            id: id,
            activeHistory: storedHistory
        ) == .accepted
    }

    @MainActor
    func invalidateHistoryRecoveryInspectionResults() {
        // Recently Deleted is always listed now; skip the work (and the copy of every
        // note) when there is nothing to inspect.
        guard !historyRecoverySnapshots.isEmpty else { return }
        historyWorkflow.invalidateInspection(
            activeHistory: storedHistory,
            shouldReschedule:
                selectedSettingsTab == .recovery
                    && !isHistoryRecoveryOperationInProgress
        )
    }

    @MainActor
    @discardableResult
    func importHistoryRecoverySnapshot(id: UUID) -> Bool {
        guard requireAvailableHistoryForMutation() else { return false }
        return historyWorkflow.requestImport(
            snapshotID: id,
            context: historyWorkflowAdmissionContext(),
            currentStore: pipelineHistoryStore,
            activeHistory: storedHistory,
            shouldRescheduleInspection: selectedSettingsTab == .recovery
        ) == .accepted
    }

    @MainActor
    @discardableResult
    func cancelHistoryRecoveryScheduledDeletion(id: UUID) -> Bool {
        historyWorkflow.requestCancelScheduledDeletion(
            snapshotID: id,
            activeStore: pipelineHistoryStore,
            activeHistory: storedHistory,
            shouldRescheduleInspection: selectedSettingsTab == .recovery
        ) == .accepted
    }

    @MainActor
    @discardableResult
    func deleteHistoryRecoverySnapshot(id: UUID) -> Bool {
        historyWorkflow.requestDeleteSnapshot(
            snapshotID: id,
            activeStore: pipelineHistoryStore,
            activeHistory: storedHistory,
            shouldRescheduleInspection: selectedSettingsTab == .recovery
        ) == .accepted
    }

    private static func recoverRecordingJournalsBeforeHistoryLoad(
        recordingJournalStore: RecordingJournalStore,
        historyStore: PipelineHistoryStore,
        storageLayout: AppStateStorageLayout
    ) {
        let executor = RecordingJournalRecoveryExecutor(
            store: recordingJournalStore
        )
        let historyBridge = RecordingRecoveryHistory(
            journalStore: recordingJournalStore,
            historyStore: historyStore
        )
        let noteAssetStore = NoteAssetStore(
            storageLayout: storageLayout
        )
        for result in executor.recoverAll() {
            switch historyBridge.apply(result, maxCount: Int.max) {
            case .recovered(let removedAssets):
                if !removedAssets.isEmpty,
                   historyStore.referenceTrust.permitsStartupReferenceCleanup {
                    let survivingHistory = historyStore.loadAllHistory()
                    guard historyStore.availability == .ready,
                          historyStore.referenceTrust
                        .permitsStartupReferenceCleanup else {
                        continue
                    }
                    let deletable = Self.deletableAssets(
                        removed: removedAssets,
                        survivingHistory: survivingHistory
                    )
                    for assets in deletable {
                        try? noteAssetStore.deleteAssets(
                            audioFileName: assets.audioFileName,
                            transcriptFileName: assets.transcriptFileName
                        )
                    }
                }
            case .discarded:
                continue
            case .unrecovered(_, let context):
                // The note says what happened; the log carries no paths.
                print("Recording journal could not be recovered: \(context.status)")
            case .skipped:
                print("Skipped a recording journal that cannot be matched to a note")
            }
        }
        // No recording is active at launch. A recording note that journal
        // recovery did not turn into a placeholder has nothing to recover.
        for item in historyStore.loadAllHistory() where item.isUnfinishedRecordingNote {
            _ = try? historyStore.delete(id: item.id)
        }
    }

    private static func protectedInflightAudioFileNames(
        store: RecordingJournalStore
    ) -> Set<String> {
        Set(
            InflightRecordingRecovery(store: store).scan().compactMap { candidate in
                candidate.protectedPermanentFileName
                    ?? candidate.promotion?.fileName
            }
        )
    }

    private static func hasStoredAssets(
        audioDirectory: URL,
        transcriptDirectory: URL
    ) -> Bool {
        let fileManager = FileManager.default
        for directory in [audioDirectory, transcriptDirectory] {
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            guard let fileNames = try? fileManager.contentsOfDirectory(
                atPath: directory.path
            ) else {
                return true
            }
            if fileNames.contains(where: { $0 != "inflight" }) {
                return true
            }
        }
        return false
    }

    private static func hasUnreferencedStoredAssets(
        audioDirectory: URL,
        transcriptDirectory: URL,
        referencedAudioFileNames: Set<String>,
        referencedTranscriptFileNames: Set<String>
    ) -> Bool {
        let fileManager = FileManager.default
        let directories = [
            (audioDirectory, referencedAudioFileNames),
            (transcriptDirectory, referencedTranscriptFileNames)
        ]
        for (directory, referencedFileNames) in directories {
            guard fileManager.fileExists(atPath: directory.path) else { continue }
            guard let fileNames = try? fileManager.contentsOfDirectory(
                atPath: directory.path
            ) else {
                return true
            }
            if fileNames.contains(where: {
                $0 != "inflight" && !referencedFileNames.contains($0)
            }) {
                return true
            }
        }
        return false
    }

    private static func markAssetReferencesIncomplete(storageRoot: URL) {
        let markerURL = storageRoot
            .appendingPathComponent("History Recovery", isDirectory: true)
            .appendingPathComponent(
                "asset-references-incomplete",
                isDirectory: true
            )
        do {
            try FileManager.default.createDirectory(
                at: markerURL,
                withIntermediateDirectories: true
            )
        } catch {
            print("Failed to preserve incomplete history-reference evidence: \(error)")
        }
    }

    func loadTranscript(from fileName: String) -> String? {
        try? noteAssetStore.loadTranscript(fileName: fileName)
    }

    static func fileSizeBytes(for fileURL: URL) -> Int64? {
        (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
    }

    private func recordingJournalID(
        forAudioFileName fileName: String
    ) -> UUID? {
        guard fileName.hasSuffix(".wav") else { return nil }
        let identifier = String(fileName.dropLast(4))
        guard let recordingID = UUID(uuidString: identifier),
              let manifest = try? recordingJournalStore.loadManifest(
                  recordingID: recordingID
              ),
              manifest.promotion?.fileName == fileName else {
            return nil
        }
        return recordingID
    }

    static func deletableAssets(
        removed: [DeletedPipelineHistoryAssets],
        survivingHistory: [PipelineHistoryItem]
    ) -> [DeletedPipelineHistoryAssets] {
        let referencedAudioFileNames = Set(
            survivingHistory.compactMap(\.audioFileName)
        )
        let referencedTranscriptFileNames = Set(
            survivingHistory.compactMap(\.transcriptFileName)
        )
        return removed.map { assets in
            DeletedPipelineHistoryAssets(
                historyID: assets.historyID,
                audioFileName: assets.audioFileName.flatMap {
                    referencedAudioFileNames.contains($0) ? nil : $0
                },
                transcriptFileName: assets.transcriptFileName.flatMap {
                    referencedTranscriptFileNames.contains($0) ? nil : $0
                }
            )
        }.filter {
            $0.audioFileName != nil || $0.transcriptFileName != nil
        }
    }

    @MainActor
    private func cleanupDeletedPipelineHistoryAssets(
        _ assets: DeletedPipelineHistoryAssets,
        survivingHistory: [PipelineHistoryItem]? = nil
    ) {
        transcriptionRetryWorkflow.forget(noteID: assets.historyID)
        speakerLabels.forget(assets.historyID)
        cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
            historyID: assets.historyID,
            store: cloudTranscriptionJobStore
        )
        cloudTranscriptionProgressByHistoryID.removeValue(
            forKey: assets.historyID
        )
        retryingItemIDs.remove(assets.historyID)
        noteWorkBoard.forget(assets.historyID.uuidString)
        let canDeleteAssets = survivingHistory != nil
            || (
                pipelineHistoryStore.availability == .ready
                    && pipelineHistoryStore.referenceTrust
                        .permitsStartupReferenceCleanup
            )
        // Load the survivors only when files may be removed.
        let deletable = canDeleteAssets
            ? Self.deletableAssets(
                removed: [assets],
                survivingHistory: survivingHistory
                    ?? pipelineHistoryStore.loadAllHistory()
            )
            : []
        for assets in deletable {
            try? noteAssetStore.deleteAssets(
                audioFileName: assets.audioFileName,
                transcriptFileName: assets.transcriptFileName
            )
        }
        try? cloudTranscriptionJobStore.delete(
            historyID: assets.historyID,
            session: nil
        )
    }

    static func normalizeInterruptedHistoryItem(
        _ item: PipelineHistoryItem
    ) -> PipelineHistoryItem {
        item.normalizedAfterProcessInterruption()
    }

    private static func markInterruptedRecoveryPlaceholders(
        in history: [PipelineHistoryItem],
        store: PipelineHistoryStore
    ) -> [PipelineHistoryItem] {
        history.map { item in
            let updated = normalizeInterruptedHistoryItem(item)
            guard updated.postProcessingStatus != item.postProcessingStatus else {
                return item
            }
            try? store.update(updated)
            return updated
        }
    }

    @MainActor
    private func refreshTranscribingState() {
        isTranscribing = !activeTranscriptionJobs.isEmpty
        syncCriticalDictationActivity()
        meetingReminderOverlayManager.refreshVisibleReminder()
    }

    @MainActor
    private func syncCriticalDictationActivity() {
        let reason = "Quill dictation in progress"
        switch criticalDictationActivityState.update(
            isRecording: isRecording,
            activeTranscriptionJobCount: activeTranscriptionJobs.count
        ) {
        case .begin:
            ProcessInfo.processInfo.disableAutomaticTermination(reason)
        case .end:
            ProcessInfo.processInfo.enableAutomaticTermination(reason)
        case .none:
            break
        }
    }

    @MainActor
    private func registerTranscriptionJob(
        id: UUID,
        startedAt: Date,
        sessionIntent: SessionIntent,
        sessionContext: AppContext?,
        contextTask: Task<AppContext?, Never>?,
        recordingStartedAt: Date? = nil,
        recordingEndedAt: Date? = nil,
        isImportedAudio: Bool = false,
        calendarSnapshot: RecordingCalendarSnapshot? = nil
    ) {
        activeTranscriptionJobs[id] = TranscriptionJob(
            id: id,
            startedAt: startedAt,
            sessionIntent: sessionIntent,
            sessionContext: sessionContext,
            contextTask: contextTask,
            task: nil,
            audioFileName: nil,
            liveNoteID: nil,
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt,
            isImportedAudio: isImportedAudio,
            calendarSnapshot: calendarSnapshot
        )
        noteTranscriptionJobStarted(noteID: id)
        foregroundTranscriptionJobID = id
        refreshTranscribingState()
    }

    @MainActor
    private func updateTranscriptionJob(_ id: UUID, _ mutate: (inout TranscriptionJob) -> Void) {
        guard var job = activeTranscriptionJobs[id] else { return }
        let noteBefore = Self.noteWorkKey(of: job)
        mutate(&job)
        activeTranscriptionJobs[id] = job
        let noteAfter = Self.noteWorkKey(of: job)
        let move = Self.noteWorkMove(before: noteBefore, after: noteAfter, hasLiveNote: job.liveNoteID != nil)
        if let ended = move.ends { noteFirstTranscriptionEnded(noteID: ended) }
        if let started = move.starts { noteTranscriptionJobStarted(noteID: started) }
        guard job.liveNoteID != nil else { return }
        // The job's own cleanup choice can change the note's split.
        noteWorkBoard.setStage(noteCleanupStage(noteID: noteAfter), for: noteAfter.uuidString)
    }

    /// Test seams for what a retry reads (#887): the published chunk
    /// progress, and which retries resumed at launch.
    @MainActor
    func setCloudTranscriptionProgressForTesting(_ progress: [UUID: CloudTranscriptionDisplayProgress]) {
        cloudTranscriptionProgressByHistoryID = progress
    }

    @MainActor
    func setPostProcessingNoteIDsForTesting(_ noteIDs: Set<UUID>) {
        postProcessingNoteIDs = noteIDs
    }

    @MainActor
    func setStartupResumeRetryNoteIDsForTesting(_ noteIDs: Set<UUID>) {
        startupResumeRetryNoteIDs = noteIDs
    }

    /// Test seams for the board's job paths (#886): a dictation import job,
    /// its live note, its cleanup, and its finish, as the import path runs
    /// them, without a real transcription.
    @MainActor
    func registerImportJobForTesting(id: UUID) {
        registerTranscriptionJob(
            id: id,
            startedAt: Date(),
            sessionIntent: .dictation,
            sessionContext: nil,
            contextTask: nil,
            isImportedAudio: true
        )
    }

    @MainActor
    func setJobLiveNoteForTesting(_ noteID: UUID?, job: UUID) {
        updateTranscriptionJob(job) { $0.liveNoteID = noteID }
    }

    @MainActor
    func startJobCleanupForTesting(_ job: UUID) {
        _ = markTranscriptionJobPostProcessing(job)
    }

    @MainActor
    func finishTranscriptionJobForTesting(_ id: UUID) {
        finishTranscriptionJob(id)
    }

    @MainActor
    private func finishTranscriptionJob(_ id: UUID) {
        textInsertionPlans.removeValue(forKey: id)
        inAppRecordingJobIDs.remove(id)
        let workNoteID = activeTranscriptionJobs[id].map(Self.noteWorkKey(of:))
        if let noteID = activeTranscriptionJobs[id]?.liveNoteID {
            removeUnfinishedRecordingNote(id: noteID)
        }
        activeTranscriptionJobs.removeValue(forKey: id)
        if let noteID = postProcessingNoteIDByJobID.removeValue(forKey: id) {
            endPostProcessing(
                noteID: noteID,
                stopSwitch: postProcessingStopSwitchByJobID.removeValue(forKey: id)
            )
        }
        if let workNoteID { noteFirstTranscriptionEnded(noteID: workNoteID) }
        if foregroundTranscriptionJobID == id {
            foregroundTranscriptionJobID = activeTranscriptionJobs.values.max(by: { $0.startedAt < $1.startedAt })?.id
        }
        refreshTranscribingState()
        terminateIfReady()
    }

    /// Returns the switch that lets the person stop this cleanup (#699).
    @discardableResult
    @MainActor
    private func markTranscriptionJobPostProcessing(
        _ jobID: UUID,
        intent: SessionIntent = .dictation
    ) -> PostProcessingStopSwitch? {
        guard activeTranscriptionJobs[jobID] != nil else { return nil }
        let noteID = activeTranscriptionJobs[jobID]?.liveNoteID ?? jobID
        postProcessingNoteIDByJobID[jobID] = noteID
        let stopSwitch = beginPostProcessing(noteID: noteID, intent: intent)
        postProcessingStopSwitchByJobID[jobID] = stopSwitch
        return stopSwitch
    }

    /// Edit Mode's transform isn't a cleanup the person can stop alone, so
    /// it gets no switch and the toolbar shows progress.
    @MainActor
    private func beginPostProcessing(
        noteID: UUID,
        intent: SessionIntent
    ) -> PostProcessingStopSwitch? {
        postProcessingNoteIDs.insert(noteID)
        // Cleanup takes over from the note's transcription in one change, or
        // starts on its own (Retry Post-processing). Edit Mode never reports.
        let reportsProgress: Bool
        if case .command = intent { reportsProgress = false } else { reportsProgress = true }
        switch noteWork(noteID).transcription {
        case .running?, .resumingCloud?:
            sendNoteWork(.transcriptionFinished(cleanupFollows: true, cleanupReportsProgress: reportsProgress), noteID: noteID)
        default:
            sendNoteWork(.cleanupStarted(reportsProgress: reportsProgress), noteID: noteID)
        }
        if case .command = intent {
            postProcessingStopSwitches.removeValue(forKey: noteID)
            return nil
        }
        let stopSwitch = PostProcessingStopSwitch()
        postProcessingStopSwitches[noteID] = stopSwitch
        stopSwitch.onProgress { [weak self, weak stopSwitch] in
            Task { @MainActor [weak self, weak stopSwitch] in
                guard let self, let stopSwitch,
                      self.postProcessingStopSwitches[noteID] === stopSwitch,
                      let progress = stopSwitch.progress else { return }
                // The switch keeps the reports in order with the shared
                // forward-only rule: a fallback model's new split continues
                // from where the bar is, and a late report is dropped.
                // Reading its newest value here keeps the bar right however
                // these main-actor hops are ordered.
                if self.postProcessingProgressByNoteID[noteID] != progress {
                    self.postProcessingProgressByNoteID[noteID] = progress
                    // The switch keeps the Mac's one attempt forward-only.
                    self.sendNoteWork(.cleanupProgressed(progress), noteID: noteID)
                }
            }
        }
        return stopSwitch
    }

    /// Ends the cleanup `beginPostProcessing` started. A newer cleanup of the
    /// same note keeps its own switch.
    @MainActor
    private func endPostProcessing(noteID: UUID, stopSwitch: PostProcessingStopSwitch?) {
        postProcessingNoteIDs.remove(noteID)
        if let stopSwitch, postProcessingStopSwitches[noteID] === stopSwitch {
            postProcessingStopSwitches.removeValue(forKey: noteID)
        }
        // A retry's cleanup ends inside the retry, before the new transcript
        // is saved: its work stays on the board until the retry ends
        // (`noteRetriesChanged`), as the retry set kept it before.
        if !retryingItemIDs.contains(noteID) {
            sendNoteWork(.cleanupEnded, noteID: noteID)
        }
        // A newer cleanup of the same note keeps its own progress.
        if postProcessingStopSwitches[noteID] == nil {
            postProcessingProgressByNoteID.removeValue(forKey: noteID)
        }
    }

    /// User-facing processing stage of the foreground job for the menu bar.
    var transcribingStatusTitle: String {
        let isPostProcessing = foregroundTranscriptionJobID.map {
            postProcessingNoteIDByJobID[$0] != nil
        } ?? false
        return localizedCatalogString(
            isPostProcessing ? "Post-processing..." : "Transcribing..."
        )
    }

    @MainActor
    private func foregroundTranscriptionJob() -> TranscriptionJob? {
        guard let foregroundTranscriptionJobID else { return nil }
        return activeTranscriptionJobs[foregroundTranscriptionJobID]
    }

    @MainActor
    private func cleanupActiveAudioRecordersIfIdle() {
        guard !isRecording else { return }
        audioRecorder.cleanup()
        systemAudioRecorder.cleanup()
        systemDefaultAndSystemAudioRecorder.cleanup()
        activeAudioInputID = nil
        refreshAvailableMicrophonesIfNeeded()
    }

    @MainActor
    private func clearAudioRecorderCallbacks() {
        audioRecorder.onRecordingReady = nil
        audioRecorder.onRecordingFailure = nil
        audioRecorder.onPCM16Samples = nil
        systemAudioRecorder.onRecordingReady = nil
        systemAudioRecorder.onRecordingFailure = nil
        systemAudioRecorder.onPCM16Samples = nil
        systemDefaultAndSystemAudioRecorder.onRecordingReady = nil
        systemDefaultAndSystemAudioRecorder.onRecordingFailure = nil
        systemDefaultAndSystemAudioRecorder.onRecordingDegraded = nil
    }

    @MainActor
    private func configureSelectedAudioRecorderCallbacks(
        inputID: String,
        onReady: @escaping () -> Void,
        onFailure: @escaping (Error) -> Void,
        onDegraded: ((DegradedCombinedCaptureSource) -> Void)? = nil
    ) {
        clearAudioRecorderCallbacks()
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            systemDefaultAndSystemAudioRecorder.onRecordingReady = onReady
            systemDefaultAndSystemAudioRecorder.onRecordingFailure = onFailure
            systemDefaultAndSystemAudioRecorder.onRecordingDegraded = onDegraded
        } else if AudioInputDevice.isSystemAudio(inputID) {
            systemAudioRecorder.onRecordingReady = onReady
            systemAudioRecorder.onRecordingFailure = onFailure
        } else {
            audioRecorder.onRecordingReady = onReady
            audioRecorder.onRecordingFailure = onFailure
        }
    }

    // MARK: - Microphone hints (#214)

    /// How often the microphone hints are re-evaluated. Fine enough for the
    /// 5 s input-lost and 10 s quiet thresholds, and cheap on the main thread.
    private static let recordingInputHintPollInterval: TimeInterval = 1

    /// Uptime excludes time spent asleep, so a sleep/wake cycle never counts
    /// toward the starvation or quiet windows.
    private static func recordingInputHintNow() -> TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    /// Starts (or, after an input switch, resumes) the informational
    /// microphone hints for the active recording. Hints never stop or change
    /// the recording. They run only when Quill's own microphone recorder is
    /// capturing (Microphone or System default + System Audio), not for System
    /// Audio only or an engine that records on its own.
    @MainActor
    private func resumeRecordingInputHints(inputID: String, sessionID: UUID) {
        pauseRecordingInputHints()
        guard !AudioInputDevice.isSystemAudio(inputID),
              isCurrentRecordingSession(sessionID) else {
            return
        }
        let now = Self.recordingInputHintNow()
        if recordingInputHintState?.sessionID != sessionID {
            recordingInputHintState = RecordingInputHintState(sessionID: sessionID)
        }
        recordingInputHintState?.resume(at: now)
        recordingInputHintInputID = inputID

        recordingInputHintLevelCancellable = audioRecorder.$audioLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] level in
                guard let self,
                      self.recordingInputHintState?.sessionID == sessionID else { return }
                self.recordingInputHintState?.observeLevel(level)
                self.refreshRecordingInputHint()
            }

        recordingInputHintWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Capture restarts after wake; give it a fresh grace window.
            MainActor.assumeIsolated {
                self?.recordingInputHintState?.rearmStarvation(
                    at: Self.recordingInputHintNow()
                )
                self?.refreshRecordingInputHint()
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + Self.recordingInputHintPollInterval,
            repeating: Self.recordingInputHintPollInterval
        )
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.tickRecordingInputHints(sessionID: sessionID)
            }
        }
        timer.resume()
        recordingInputHintTimer = timer
    }

    /// Stops evaluating and hides any visible hint. Per-recording state is
    /// kept so an input switch resumes the same quiet window and the quiet
    /// hint still appears at most once per recording.
    @MainActor
    private func pauseRecordingInputHints() {
        recordingInputHintTimer?.cancel()
        recordingInputHintTimer = nil
        recordingInputHintLevelCancellable?.cancel()
        recordingInputHintLevelCancellable = nil
        if let recordingInputHintWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(recordingInputHintWakeObserver)
        }
        recordingInputHintWakeObserver = nil
        recordingInputHintInputID = nil
        if presentedRecordingInputHint != nil {
            presentedRecordingInputHint = nil
            overlayManager.hideRecordingHint()
        }
    }

    @MainActor
    private func tickRecordingInputHints(sessionID: UUID) {
        guard isRecording,
              isCurrentRecordingSession(sessionID),
              recordingInputHintState?.sessionID == sessionID else {
            pauseRecordingInputHints()
            return
        }
        // An input switch owns the recorder until it finishes; the switch
        // pauses hints and resumes them with a fresh baseline afterwards.
        let isSuspended = activeInputSwitchToken != nil
            || audioRecorder.isCaptureSessionInterrupted
        recordingInputHintState?.tick(
            now: Self.recordingInputHintNow(),
            bufferCount: audioRecorder.capturedBufferCount,
            isCaptureSuspended: isSuspended
        )
        refreshRecordingInputHint()
    }

    @MainActor
    private func refreshRecordingInputHint() {
        var hint = recordingInputHintState?.currentHint
        // When the microphone already failed in a combined recording, the
        // degraded-capture notice explains it; don't repeat it here.
        if let inputID = recordingInputHintInputID,
           AudioInputDevice.isSystemDefaultAndSystemAudio(inputID),
           systemDefaultAndSystemAudioRecorder.currentMissingSource == .microphone {
            hint = nil
        }
        guard hint != presentedRecordingInputHint else { return }
        presentedRecordingInputHint = hint
        guard let hint else {
            overlayManager.hideRecordingHint()
            return
        }
        overlayManager.showRecordingHint(
            localizedCatalogString(hint.messageKey),
            severity: hint.severity,
            announce: hint.isAnnouncedToVoiceOver,
            reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
        )
    }

    private func activeRecorderAudioLevelPublisher(inputID: String) -> AnyPublisher<Float, Never> {
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            return systemDefaultAndSystemAudioRecorder.$audioLevel.eraseToAnyPublisher()
        }
        if AudioInputDevice.isSystemAudio(inputID) {
            return systemAudioRecorder.$audioLevel.eraseToAnyPublisher()
        }
        return audioRecorder.$audioLevel.eraseToAnyPublisher()
    }

    private func setActiveRecorderPCMHandler(_ handler: ((Data) -> Void)?) {
        let inputID = activeAudioInputID ?? selectedMicrophoneID
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            audioRecorder.onPCM16Samples = nil
            systemAudioRecorder.onPCM16Samples = nil
        } else if AudioInputDevice.isSystemAudio(inputID) {
            systemAudioRecorder.onPCM16Samples = handler
            audioRecorder.onPCM16Samples = nil
        } else {
            audioRecorder.onPCM16Samples = handler
            systemAudioRecorder.onPCM16Samples = nil
        }
    }

    @MainActor
    private func startSelectedAudioRecorder(
        selection: RecordingAudioSelection,
        sessionID: UUID
    ) async throws -> DegradedCombinedCaptureSource? {
        let inputID = selection.inputID
        let controller = try makeActiveSegmentedJournalController(inputID: inputID)
        attachSegmentedJournalSinks(controller.activeSegment, inputID: inputID)
        do {
            let degradedSource = try await startPhysicalAudioRecorder(selection: selection)
            guard isCurrentRecordingSession(sessionID),
                  activeSegmentedJournalController?.recordingID == sessionID else {
                return degradedSource
            }
            if let degradedSource {
                try markDegradedJournalSourceUnavailableAtStart(
                    controller: controller,
                    degradedSource: degradedSource
                )
            }
            controller.startCheckpointing { [weak self] error in
                DispatchQueue.main.async {
                    self?.reportRecordingJournalCheckpointFailure(error)
                }
            }
            return degradedSource
        } catch {
            guard isCurrentRecordingSession(sessionID),
                  activeSegmentedJournalController?.recordingID == sessionID else {
                throw error
            }
            if let sourceFailure = controller.terminalPersistenceFailure {
                handleRecordingJournalPersistenceFailure(sourceFailure)
                throw error
            }
            detachSegmentedJournalSinks()
            activeSegmentedJournalController = nil
            await cancelPhysicalAudioRecorder(inputID: inputID)
            discardSegmentedJournal(controller)
            throw error
        }
    }

    @MainActor
    private func startPhysicalAudioRecorder(
        selection: RecordingAudioSelection
    ) async throws -> DegradedCombinedCaptureSource? {
        let inputID = selection.inputID
        let microphoneUsedSystemDefaultFallback: Bool
        var degradedSource: DegradedCombinedCaptureSource?
        switch AudioRecordingSource(inputID: inputID) {
        case .microphone:
            let result = try audioRecorder.startRecording(deviceUID: inputID)
            microphoneUsedSystemDefaultFallback = result.usedSystemDefaultFallback
        case .systemAudio:
            try await systemAudioRecorder.startRecording()
            microphoneUsedSystemDefaultFallback = false
        case .microphoneAndSystemAudio:
            let result = try await systemDefaultAndSystemAudioRecorder.startRecording(
                microphoneDeviceUID: selection.microphoneDeviceID
            )
            microphoneUsedSystemDefaultFallback =
                result.microphoneUsedSystemDefaultFallback
            degradedSource = result.missingSource
        }

        if microphoneUsedSystemDefaultFallback {
            applySystemDefaultMicrophoneFallback(for: inputID)
        }
        return degradedSource
    }

    @MainActor
    private func applySystemDefaultMicrophoneFallback(for inputID: String) {
        selectedMicrophoneDeviceID = AudioInputDevice.defaultMicrophoneID
        if AudioInputDevice.isMicrophoneOnly(inputID) {
            selectedMicrophoneID = AudioInputDevice.defaultMicrophoneID
            activeAudioInputID = AudioInputDevice.defaultMicrophoneID
        }
        refreshOverlayInputOptions()
    }

    @MainActor
    private func isCurrentRecordingSession(_ sessionID: UUID) -> Bool {
        isRecording
            && activeRecordingTriggerMode != nil
            && activeRecordingID == sessionID
    }

    @MainActor
    private func finishPhysicalAudioStart(_ operationID: UUID) {
        _ = physicalAudioStartLifecycle.finish(operationID)
    }

    @MainActor
    private func takeLiveTranscriberIfOwned(
        _ transcriber: any LiveTranscriber
    ) -> (any LiveTranscriber)? {
        guard let current = liveTranscriber, current === transcriber else {
            return nil
        }
        liveTranscriber = nil
        liveTranscriptionSession = nil
        return current
    }

    @MainActor
    private func rollbackStalePhysicalAudioStart(
        operationID: UUID,
        inputID: String,
        liveTranscriber: (any LiveTranscriber)? = nil
    ) {
        liveTranscriber?.cancel()
        guard physicalAudioStartLifecycle.beginCleanup(for: operationID) else {
            return
        }
        cancelPhysicalAudioRecorder(inputID: inputID) { [weak self] in
            Task { @MainActor [weak self] in
                _ = self?.physicalAudioStartLifecycle.finish(operationID)
            }
        }
    }

    /// The message a partial combined start surfaces, naming which source
    /// is missing and which one recording continues with.
    static func degradedCombinedCaptureMessage(missing: DegradedCombinedCaptureSource) -> String {
        switch missing {
        case .microphone:
            return localizedCatalogString("No mic — recording with System Audio only")
        case .systemAudio:
            return localizedCatalogString("No System Audio — recording with Mic only")
        }
    }

    @MainActor
    private func reconcileDegradedCombinedCaptureNotice(
        _ degradedSource: DegradedCombinedCaptureSource?,
        sessionID: UUID
    ) {
        let message = degradedSource.map {
            Self.degradedCombinedCaptureMessage(missing: $0)
        }
        overlayManager.reconcileDegradedCombinedCaptureNotice(
            message: message,
            sessionID: sessionID,
            reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
        )
    }

    @MainActor
    private func checkpointCombinedRecordingJournalAfterFirstReady(
        inputID: String,
        sessionID: UUID
    ) {
        guard AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) else {
            return
        }
        guard isCurrentRecordingSession(sessionID),
              let controller = activeSegmentedJournalController,
              controller.recordingID == sessionID else {
            return
        }
        do {
            try controller.checkpoint()
        } catch {
            reportRecordingJournalCheckpointFailure(error)
        }
    }

    private func markDegradedJournalSourceUnavailableAtStart(
        controller: SegmentedRecordingJournalController,
        degradedSource: DegradedCombinedCaptureSource
    ) throws {
        let sourceKind: RecordingJournalSourceKind = switch degradedSource {
        case .microphone: .microphone
        case .systemAudio: .systemAudio
        }
        try controller.markActiveSourceUnavailableAtStart(sourceKind)
    }

    private func markDegradedJournalSourceUnavailableDuringRecording(
        controller: SegmentedRecordingJournalController,
        degradedSource: DegradedCombinedCaptureSource
    ) throws {
        let sourceKind: RecordingJournalSourceKind = switch degradedSource {
        case .microphone: .microphone
        case .systemAudio: .systemAudio
        }
        try controller.markActiveSourceUnavailableDuringRecording(sourceKind)
    }

    private func journalSourceRequests(
        for inputID: String
    ) -> [RecordingJournalSegmentSourceRequest] {
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            return [
                RecordingJournalSegmentSourceRequest(id: UUID(), kind: .microphone),
                RecordingJournalSegmentSourceRequest(id: UUID(), kind: .systemAudio)
            ]
        }
        return [RecordingJournalSegmentSourceRequest(
            id: UUID(),
            kind: AudioInputDevice.isSystemAudio(inputID)
                ? .systemAudio
                : .microphone
        )]
    }

    private func attachSegmentedJournalSinks(
        _ handle: SegmentedRecordingJournalSegmentHandle,
        inputID: String
    ) {
        audioRecorder.normalizedPCM16Sink = handle.microphoneSink
        systemAudioRecorder.normalizedPCM16Sink = handle.systemAudioSink
    }

    private func detachSegmentedJournalSinks() {
        audioRecorder.normalizedPCM16Sink = nil
        systemAudioRecorder.normalizedPCM16Sink = nil
    }

    @MainActor
    private func makeActiveSegmentedJournalController(
        inputID: String
    ) throws -> SegmentedRecordingJournalController {
        if let activeSegmentedJournalController {
            return activeSegmentedJournalController
        }
        let recordingID = activeRecordingID ?? UUID()
        activeRecordingID = recordingID
        let startedAt = Date(
            timeIntervalSince1970: floor(Date().timeIntervalSince1970 * 1_000) / 1_000
        )
        let request = SegmentedRecordingJournalCreateRequest(
            recordingID: recordingID,
            segmentID: UUID(),
            startedAt: startedAt,
            monotonicAnchorNanoseconds: RecordingMonotonicClock.nowNanoseconds(),
            sources: journalSourceRequests(for: inputID),
            pipeline: recordingPipelineSnapshot()
        )
        let controller = try SegmentedRecordingJournalController(
            request: request,
            store: recordingJournalStore,
            onTerminalPersistenceFailure: { [weak self] sourceFailure in
                Task { @MainActor [weak self] in
                    self?.handleRecordingJournalPersistenceFailure(sourceFailure)
                }
            },
            makeWriter: { try RecordingPCMJournalWriter(session: $0, store: $1) }
        )
        activeSegmentedJournalController = controller
        return controller
    }

    @MainActor
    private func handleRecordingJournalPersistenceFailure(
        _ sourceFailure: RecordingJournalSourcePersistenceFailure
    ) {
        guard isRecording,
              activeRecordingTriggerMode != nil,
              let controller = activeSegmentedJournalController,
              controller.recordingID == sourceFailure.recordingID,
              activeRecordingStorageFailureID == nil else {
            return
        }
        let physicalStopInProgress = isActiveInputSwitchPhysicalStopInProgress
        prepareForRecordingJournalPersistenceFailure(sourceFailure)
        if physicalStopInProgress { return }

        let cleanupID = beginPhysicalAudioCleanup()
        let inputID = activeAudioInputID ?? selectedMicrophoneID
        stopPhysicalAudioRecorder(inputID: inputID) { [weak self] temporaryURLs in
            guard let self else {
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                return
            }
            _ = self.physicalAudioStartLifecycle.finish(cleanupID)
            self.finishRecordingAfterJournalPersistenceFailure(
                controller: controller,
                sourceFailure: sourceFailure,
                temporaryURLs: temporaryURLs
            )
        }
    }

    @MainActor
    private func handleRecordingJournalPersistenceFailure(
        _ sourceFailure: RecordingJournalSourcePersistenceFailure,
        alreadyStoppedTemporaryURLs temporaryURLs: [URL]
    ) {
        guard isRecording,
              activeRecordingTriggerMode != nil,
              let controller = activeSegmentedJournalController,
              controller.recordingID == sourceFailure.recordingID,
              activeRecordingStorageFailureID == nil else {
            for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
            return
        }
        prepareForRecordingJournalPersistenceFailure(sourceFailure)
        finishRecordingAfterJournalPersistenceFailure(
            controller: controller,
            sourceFailure: sourceFailure,
            temporaryURLs: temporaryURLs
        )
    }

    @MainActor
    private func prepareForRecordingJournalPersistenceFailure(
        _ sourceFailure: RecordingJournalSourcePersistenceFailure
    ) {
        overlayManager.endDegradedCombinedCaptureNoticeSession()
        activeRecordingStorageFailureID = sourceFailure.recordingID
        detachSegmentedJournalSinks()
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        cancelPendingShortcutStart()
        cancelRecordingInitializationTimer()
        clearAudioRecorderCallbacks()
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()
        contextCaptureTask?.cancel()
        contextCaptureTask = nil
        capturedContext = nil
        liveTranscriber?.cancel()
        liveTranscriber = nil
        liveTranscriptionSession = nil
        tearDownRealtimeService()
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        currentSessionIntent = .dictation
        activeRecordingStartedAt = nil
        activeRecordingCalendarSnapshot = nil
        activeRecordingTranscriptionEnabled = nil
        isRecording = false
        restoreAudioInterruptionIfNeeded()
        syncCriticalDictationActivity()

        let message = localizedCatalogString(
            sourceFailure.failure.reason.overlayLocalizationKey
        )
        statusText = localizedCatalogString(
            sourceFailure.failure.reason.titleLocalizationKey
        )
        errorMessage = message
        // The recording has already stopped here (storage failure), so this
        // is an error, not a warning.
        overlayManager.showRecordingNotice(
            message,
            severity: .error,
            reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
        )
    }

    private func finishRecordingAfterJournalPersistenceFailure(
        controller: SegmentedRecordingJournalController,
        sourceFailure: RecordingJournalSourcePersistenceFailure,
        temporaryURLs: [URL]
    ) {
        for url in temporaryURLs {
            try? FileManager.default.removeItem(at: url)
        }
        recordingJournalFinalizationQueue.async {
            let result = self.recoverRecordingAfterJournalPersistenceFailure(
                controller: controller
            )
            Task { @MainActor [weak self] in
                self?.completeRecordingStorageFailureRecovery(
                    result,
                    sourceFailure: sourceFailure
                )
            }
        }
    }

    private func recoverRecordingAfterJournalPersistenceFailure(
        controller: SegmentedRecordingJournalController
    ) -> Result<RecoveredRecordingArtifact, Error> {
        do {
            _ = try controller.closeAfterPersistenceFailure()
            let artifact = try SegmentedRecordingArtifactFinalizer(
                store: recordingJournalStore,
                mixdownService: AudioMixdownService()
            ).finalizeAndPromote(recordingID: controller.recordingID)
            let manifest = try recordingJournalStore.loadManifest(
                recordingID: controller.recordingID
            )
            return .success(RecoveredRecordingArtifact(
                recordingID: artifact.recordingID,
                audioURL: artifact.destinationURL,
                promotion: artifact.promotion,
                manifest: manifest,
                mode: artifact.mode
            ))
        } catch {
            return .failure(error)
        }
    }

    @MainActor
    private func completeRecordingStorageFailureRecovery(
        _ result: Result<RecoveredRecordingArtifact, Error>,
        sourceFailure: RecordingJournalSourcePersistenceFailure
    ) {
        defer {
            activeSegmentedJournalController = nil
            activeRecordingID = nil
            activeRecordingStorageFailureID = nil
            cleanupActiveAudioRecordersIfIdle()
            restoreAudioInterruptionIfNeeded()
            refreshAvailableMicrophonesIfNeeded()
        }

        switch result {
        case .success(let recovered):
            if let liveNoteID = currentRecordingLiveNoteID {
                currentRecordingLiveNoteID = nil
                // The recovered placeholder takes over a note with the same
                // ID in place, keeping a title typed while recording.
                if liveNoteID != recovered.recordingID {
                    pipelineHistory.removeAll { $0.id == liveNoteID }
                    if let deletedAssets = try? pipelineHistoryStore.delete(id: liveNoteID) {
                        cleanupDeletedPipelineHistoryAssets(deletedAssets)
                    }
                }
            }
            do {
                let removedAssets = try RecordingRecoveryHistory(
                    journalStore: recordingJournalStore,
                    historyStore: pipelineHistoryStore
                ).persist(recovered, maxCount: maxPipelineHistoryCount)
                for assets in removedAssets {
                    cleanupDeletedPipelineHistoryAssets(assets)
                }
                if let item = pipelineHistoryStore.loadAllHistory().first(where: {
                    $0.id == recovered.recordingID
                }), item.isIncompleteTranscription {
                    try pipelineHistoryStore.update(
                        item.markInterruptedBeforeCompletion()
                    )
                }
                applyLoadedHistory(Self.markInterruptedRecoveryPlaceholders(
                    in: pipelineHistoryStore.loadAllHistory(),
                    store: pipelineHistoryStore
                ))
                let context = RecoveredRecordingContext(
                    mode: recovered.mode,
                    interruptionReason: recovered.interruptionReason
                )
                statusText = localizedCatalogString(context.titleLocalizationKey)
                errorMessage = context.localizedDescription()
            } catch {
                removeUnfinishedRecordingNote(id: recovered.recordingID)
                showRecordingStorageRecoveryFailure(error)
            }
        case .failure(let error):
            discardCurrentRecordingNote()
            showRecordingStorageRecoveryFailure(error)
        }
    }

    @MainActor
    private func showRecordingStorageRecoveryFailure(_ error: Error) {
        os_log(
            .error,
            log: recordingLog,
            "recording storage recovery failed: %{public}@",
            error.localizedDescription
        )
        let message = localizedCatalogString(
            "Free up space or restore storage access, then relaunch Quill to recover the audio."
        )
        statusText = localizedCatalogString("Error")
        errorMessage = message
        overlayManager.showError(message)
    }

    @MainActor
    private func reportRecordingJournalCheckpointFailure(_ error: Error) {
        let message = localizedCatalogString(
            "Unexpected quit recovery is unavailable for this recording. Recording continues normally."
        )
        errorMessage = LocalizedUserMessage.providerFailure(
            prefix: message,
            providerDetail: error.localizedDescription
        )
        overlayManager.showRecordingNotice(
            message,
            severity: .warning,
            reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
        )
    }

    private func stopPhysicalAudioRecorder(
        inputID: String,
        completion: @escaping ([URL]) -> Void
    ) {
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            systemDefaultAndSystemAudioRecorder.stopRecordingSources { sources in
                completion([sources.microphoneURL, sources.systemAudioURL].compactMap { $0 })
            }
        } else if AudioInputDevice.isSystemAudio(inputID) {
            systemAudioRecorder.stopRecording { url in
                completion([url].compactMap { $0 })
            }
        } else {
            audioRecorder.stopRecording { url in
                completion([url].compactMap { $0 })
            }
        }
    }

    private func cancelPhysicalAudioRecorder(
        inputID: String,
        completion: @escaping () -> Void
    ) {
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            systemDefaultAndSystemAudioRecorder.cancelRecording(completion: completion)
        } else if AudioInputDevice.isSystemAudio(inputID) {
            systemAudioRecorder.cancelRecording(completion: completion)
        } else {
            audioRecorder.cancelRecording(completion: completion)
        }
    }

    private func cancelPhysicalAudioRecorder(inputID: String) async {
        await withCheckedContinuation { continuation in
            cancelPhysicalAudioRecorder(inputID: inputID) {
                continuation.resume()
            }
        }
    }

    private func beginPhysicalAudioCleanup() -> UUID {
        physicalAudioStartLifecycle.beginOrAdoptCleanup(fallbackID: UUID())
    }

    private func stopActiveAudioRecorder(
        completion: @escaping (StoppedAudioRecording) -> Void
    ) {
        let cleanupID = beginPhysicalAudioCleanup()
        let inputID = activeAudioInputID ?? selectedMicrophoneID
        stopPhysicalAudioRecorder(inputID: inputID) { [weak self] temporaryURLs in
            guard let self else {
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                completion(.empty)
                return
            }
            self.detachSegmentedJournalSinks()
            self.finishStoppedSegmentedRecording(
                temporaryURLs: temporaryURLs,
                completion: completion
            )
            _ = self.physicalAudioStartLifecycle.finish(cleanupID)
        }
    }

    private func finishStoppedSegmentedRecording(
        temporaryURLs: [URL],
        completion: @escaping (StoppedAudioRecording) -> Void
    ) {
        guard let controller = activeSegmentedJournalController else {
            for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
            completion(.empty)
            return
        }
        activeSegmentedJournalController = nil
        activeRecordingID = nil
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        recordingJournalFinalizationQueue.async {
            do {
                try controller.stopAndClose()
                let artifact = try SegmentedRecordingArtifactFinalizer(
                    store: self.recordingJournalStore,
                    mixdownService: AudioMixdownService()
                ).finalizeAndPromote(recordingID: controller.recordingID)
                let promotedManifest = try self.recordingJournalStore.loadManifest(
                    recordingID: artifact.recordingID
                )
                DispatchQueue.main.async {
                    for url in temporaryURLs where url.path != artifact.destinationURL.path {
                        try? FileManager.default.removeItem(at: url)
                    }
                    switch artifact.mode {
                    case .complete:
                        completion(.transcribable(
                            fileURL: artifact.destinationURL,
                            recoverableJournalID: nil
                        ))
                    case .partial:
                        let recovered = RecoveredRecordingArtifact(
                            recordingID: artifact.recordingID,
                            audioURL: artifact.destinationURL,
                            promotion: artifact.promotion,
                            manifest: promotedManifest,
                            mode: .partial
                        )
                        completion(.recoveredWithoutTranscription(recovered))
                    case .microphoneOnly, .systemAudioOnly:
                        completion(.preservedForRecovery(
                            recordingID: controller.recordingID,
                            message: "Unexpected segmented recovery mode"
                        ))
                    }
                }
            } catch {
                if controller.terminalPersistenceFailure != nil {
                    let result = self.recoverRecordingAfterJournalPersistenceFailure(
                        controller: controller
                    )
                    DispatchQueue.main.async {
                        for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                        switch result {
                        case .success(let recovered):
                            completion(.recoveredWithoutTranscription(recovered))
                        case .failure(let recoveryError):
                            completion(.preservedForRecovery(
                                recordingID: controller.recordingID,
                                message: recoveryError.localizedDescription
                            ))
                        }
                    }
                    return
                }
                os_log(
                    .error,
                    log: recordingLog,
                    "segmented journal finalization failed: %{public}@",
                    error.localizedDescription
                )
                try? controller.preserveForRecovery()
                DispatchQueue.main.async {
                    for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                    completion(.preservedForRecovery(
                        recordingID: controller.recordingID,
                        message: error.localizedDescription
                    ))
                }
            }
        }
    }

    private func cancelActiveAudioRecorder() {
        let cleanupID = beginPhysicalAudioCleanup()
        let inputID = activeAudioInputID ?? selectedMicrophoneID
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        detachSegmentedJournalSinks()
        cancelPhysicalAudioRecorder(inputID: inputID) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = self.physicalAudioStartLifecycle.finish(cleanupID)
                self.discardActiveSegmentedJournal()
            }
        }
    }

    private func discardActiveSegmentedJournal() {
        detachSegmentedJournalSinks()
        let controller = activeSegmentedJournalController
        activeSegmentedJournalController = nil
        activeRecordingID = nil
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        discardSegmentedJournal(controller)
    }

    private func discardSegmentedJournal(
        _ controller: SegmentedRecordingJournalController?
    ) {
        guard let controller else { return }
        do {
            try controller.discard()
        } catch {
            os_log(
                .error,
                log: recordingLog,
                "failed to delete segmented recording journal: %{public}@",
                error.localizedDescription
            )
        }
    }

    private func preserveActiveSegmentedJournalForRecovery() {
        detachSegmentedJournalSinks()
        let controller = activeSegmentedJournalController
        activeSegmentedJournalController = nil
        activeRecordingID = nil
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        if let controller {
            try? controller.preserveForRecovery()
        }
    }

    @MainActor
    private func recordingPipelineSnapshot() -> RecordingPipelineSnapshot {
        let transcriptionBackend: RecordingTranscriptionBackendSnapshot
        let transcriptionModelID: String?
        switch currentNoteBrowserTranscriptionChoice {
        case .apiStandard(let modelID):
            transcriptionBackend = .apiStandard
            transcriptionModelID = modelID
        case .apiRealtime(let modelID):
            transcriptionBackend = .apiRealtime
            transcriptionModelID = modelID
        case .nativeWhisper(let modelID):
            transcriptionBackend = .nativeWhisper
            transcriptionModelID = modelID
        case .legacyMlxWhisper(let model):
            transcriptionBackend = .legacyMlxWhisper
            transcriptionModelID = model.id
        case .localAI(let modelID):
            transcriptionBackend = .localAI
            transcriptionModelID = modelID
        case .appleLive:
            transcriptionBackend = .appleLive
            transcriptionModelID = nil
        }

        let intent: RecordingIntentSnapshot = switch currentSessionIntent.persistedIntent {
        case .dictation: .dictation
        case .commandAutomatic: .commandAutomatic
        case .commandManual: .commandManual
        }
        let trigger: RecordingTriggerSnapshot = switch activeRecordingTriggerMode {
        case .hold: .hold
        case .toggle: .toggle
        case nil: .unknown
        }

        return RecordingPipelineSnapshot(
            trigger: trigger,
            intent: intent,
            selectedText: currentSessionIntent.persistedSelectedText,
            title: activeRecordingCalendarSnapshot?.title,
            calendar: activeRecordingCalendarSnapshot,
            transcription: RecordingTranscriptionSnapshot(
                backend: transcriptionBackend,
                modelID: transcriptionModelID,
                spokenLanguageCode: transcriptionLanguage.code,
                providerSelection: transcriptionAPIURL.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty ? .defaultConfiguration : .transcriptionOverride
            ),
            processing: RecordingProcessingSnapshot(
                postProcessingEnabled: shouldTranscribeActiveRecording && activeRecordingUsesPostProcessing,
                preferredModelID: postProcessingModel,
                // Recovery treats this as a cloud model ID; a local
                // fallback is not recorded here.
                fallbackModelID: postProcessingFallbackChoice.cloudModelID,
                outputLanguage: outputLanguage,
                contextCaptureEnabled: shouldTranscribeActiveRecording && !disableContextCapture,
                instructionExecutionGuardEnabled: instructionExecutionGuardEnabled,
                customVocabulary: customVocabulary
                    .split(whereSeparator: \.isNewline)
                    .map(String.init),
                customSystemPrompt: customSystemPrompt.trimmingCharacters(
                    in: .whitespacesAndNewlines
                ).isEmpty ? nil : customSystemPrompt
            )
        )
    }

    private func completePromotedRecordingJournal(recordingID: UUID) {
        do {
            var manifest = try recordingJournalStore.loadManifest(
                recordingID: recordingID
            )
            guard manifest.state == .promoted
                    || manifest.state == .historyStored
                    || manifest.state == .finalized else {
                return
            }
            if manifest.state == .promoted {
                manifest = try recordingJournalStore.transition(
                    recordingID: recordingID,
                    to: .historyStored,
                    historyItemID: recordingID
                )
            }
            if manifest.state == .historyStored {
                _ = try recordingJournalStore.transition(
                    recordingID: recordingID,
                    to: .finalized
                )
            }
            try recordingJournalStore.removeInflightRecording(
                recordingID: recordingID
            )
        } catch RecordingJournalStoreError.recordingNotFound {
            return
        } catch {
            os_log(
                .error,
                log: recordingLog,
                "failed to complete promoted recording journal: %{public}@",
                error.localizedDescription
            )
        }
    }

    private func discardRecordingJournalAfterSuccessfulTranscription(
        recordingID: UUID
    ) {
        do {
            let manifest = try recordingJournalStore.loadManifest(
                recordingID: recordingID
            )
            guard manifest.state == .promoted else { return }
            try recordingJournalStore.removeInflightRecording(
                recordingID: recordingID
            )
        } catch RecordingJournalStoreError.recordingNotFound {
            return
        } catch {
            os_log(
                .error,
                log: recordingLog,
                "failed to remove completed recording journal: %{public}@",
                error.localizedDescription
            )
        }
    }

    /// Switches the audio input while retaining all prior segments under one
    /// durable recording manifest.
    @MainActor
    func switchActiveRecordingInput(to newInputID: String) {
        guard physicalAudioStartLifecycle.isIdle else { return }
        guard isRecording,
              activeInputSwitchToken == nil,
              let controller = activeSegmentedJournalController else {
            return
        }
        let currentInputID = activeAudioInputID ?? selectedMicrophoneID
        guard !AudioInputDevice.isSameInput(newInputID, currentInputID) else {
            return
        }
        guard canAccessRecordingInput(newInputID) else {
            errorMessage = recordingInputAccessErrorMessage(for: newInputID)
            overlayManager.showRecordingNotice(
                recordingInputAccessNotice(for: newInputID),
                severity: .warning,
                reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
            )
            return
        }
        // Combined-source selection is already disabled in both input pickers
        // while a live-only transcriber is active; this is a silent defensive
        // guard against any bypass, not a user-facing error path.
        guard isAudioInputSelectable(newInputID) else {
            return
        }

        let newSelection = RecordingAudioSelection(
            inputID: newInputID,
            microphoneDeviceID: selectedMicrophoneDeviceID
        )
        let switchToken = UUID()
        guard physicalAudioStartLifecycle.begin(switchToken) else { return }
        activeInputSwitchToken = switchToken
        isActiveInputSwitchPhysicalStopInProgress = true
        let restartsLiveTranscription = finishLiveTranscriberSegmentForInputSwitch()
        // Start the next transcriber while the old recorder stops, so the new
        // recorder never waits for Apple Speech and no recorded audio is lost.
        let replacementLiveTranscriber = restartsLiveTranscription
            ? startReplacementLiveTranscriber(
                recordingSessionID: controller.recordingID,
                switchToken: switchToken
            )
            : nil
        tearDownRealtimeService()
        setActiveRecorderPCMHandler(nil)
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()

        stopPhysicalAudioRecorder(inputID: currentInputID) { [weak self] temporaryURLs in
            guard let self else {
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                return
            }
            self.isActiveInputSwitchPhysicalStopInProgress = false
            var didHandOffReplacementLiveTranscriber = false
            defer {
                if !didHandOffReplacementLiveTranscriber {
                    self.settleReplacementLiveTranscriber(
                        replacementLiveTranscriber,
                        recordingSessionID: controller.recordingID,
                        switchToken: switchToken
                    )
                }
            }
            guard self.activeInputSwitchToken == switchToken,
                  self.isRecording else {
                self.finishPhysicalAudioStart(switchToken)
                if self.activeRecordingStorageFailureID == controller.recordingID,
                   let sourceFailure = controller.terminalPersistenceFailure {
                    self.finishRecordingAfterJournalPersistenceFailure(
                        controller: controller,
                        sourceFailure: sourceFailure,
                        temporaryURLs: temporaryURLs
                    )
                    return
                }
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                return
            }
            self.detachSegmentedJournalSinks()
            do {
                let handle = try controller.switchSegment(
                    segmentID: UUID(),
                    sources: self.journalSourceRequests(for: newInputID)
                )
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                self.attachSegmentedJournalSinks(handle, inputID: newInputID)
                self.selectedMicrophoneID = newInputID
                self.activeAudioInputID = newInputID
                if AudioInputDevice.isMicrophoneOnly(newInputID) {
                    self.applyAudioInterruptionIfNeeded()
                } else {
                    self.restoreAudioInterruptionIfNeeded()
                }
                self.refreshOverlayInputOptions()
                self.configureSelectedAudioRecorderCallbacks(
                    inputID: newInputID,
                    onReady: { [weak self] in
                        DispatchQueue.main.async {
                            guard let self,
                                  self.isCurrentRecordingSession(controller.recordingID),
                                  AudioInputDevice.isSameInput(
                                      self.activeAudioInputID ?? self.selectedMicrophoneID,
                                      newInputID
                                  ) else { return }
                            self.checkpointCombinedRecordingJournalAfterFirstReady(
                                inputID: newInputID,
                                sessionID: controller.recordingID
                            )
                        }
                    },
                    onFailure: { [weak self] error in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            if self.activeInputSwitchToken == switchToken {
                                self.finishAfterInputSwitchStartFailure(
                                    error,
                                    switchToken: switchToken
                                )
                            } else if self.isCurrentRecordingSession(controller.recordingID),
                                      AudioInputDevice.isSameInput(
                                          self.activeAudioInputID ?? self.selectedMicrophoneID,
                                          newInputID
                                      ) {
                                self.handleRecordingFailure(error)
                            }
                        }
                    },
                    onDegraded: { [weak self] degradedSource in
                        DispatchQueue.main.async {
                            guard let self,
                                  self.isCurrentRecordingSession(controller.recordingID),
                                  AudioInputDevice.isSameInput(
                                      self.activeAudioInputID ?? self.selectedMicrophoneID,
                                      newInputID
                                  ) else { return }
                            do {
                                try self.markDegradedJournalSourceUnavailableDuringRecording(
                                    controller: controller,
                                    degradedSource: degradedSource
                                )
                            } catch {
                                self.reportRecordingJournalCheckpointFailure(error)
                            }
                            self.reconcileDegradedCombinedCaptureNotice(
                                degradedSource,
                                sessionID: controller.recordingID
                            )
                        }
                    }
                )
                didHandOffReplacementLiveTranscriber = true
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Attach only after the new recorder has started (or failed).
                    defer {
                        self.settleReplacementLiveTranscriber(
                            replacementLiveTranscriber,
                            recordingSessionID: controller.recordingID,
                            switchToken: switchToken
                        )
                    }
                    do {
                        let degradedSource = try await self.startPhysicalAudioRecorder(selection: newSelection)
                        guard self.activeInputSwitchToken == switchToken,
                              self.isCurrentRecordingSession(controller.recordingID) else {
                            self.rollbackStalePhysicalAudioStart(
                                operationID: switchToken,
                                inputID: newInputID
                            )
                            return
                        }
                        if let degradedSource {
                            try self.markDegradedJournalSourceUnavailableAtStart(
                                controller: controller,
                                degradedSource: degradedSource
                            )
                        }
                        self.finishPhysicalAudioStart(switchToken)
                        self.activeInputSwitchToken = nil
                        self.isActiveInputSwitchPhysicalStopInProgress = false
                        self.audioLevelCancellable = self.activeRecorderAudioLevelPublisher(
                            inputID: newInputID
                        )
                        .receive(on: DispatchQueue.main)
                        .sink { [weak self] level in
                            guard let self,
                                  self.isCurrentRecordingSession(controller.recordingID) else { return }
                            self.overlayManager.updateAudioLevel(level)
                        }
                        self.resumeRecordingInputHints(
                            inputID: newInputID,
                            sessionID: controller.recordingID
                        )
                        self.reconcileDegradedCombinedCaptureNotice(
                            degradedSource,
                            sessionID: controller.recordingID
                        )
                    } catch {
                        guard self.activeInputSwitchToken == switchToken,
                              self.isCurrentRecordingSession(controller.recordingID) else {
                            self.rollbackStalePhysicalAudioStart(
                                operationID: switchToken,
                                inputID: newInputID
                            )
                            return
                        }
                        self.finishPhysicalAudioStart(switchToken)
                        self.finishAfterInputSwitchStartFailure(
                            error,
                            switchToken: switchToken
                        )
                    }
                }
            } catch {
                if let sourceFailure = controller.terminalPersistenceFailure {
                    self.finishPhysicalAudioStart(switchToken)
                    self.handleRecordingJournalPersistenceFailure(
                        sourceFailure,
                        alreadyStoppedTemporaryURLs: temporaryURLs
                    )
                    return
                }
                for url in temporaryURLs { try? FileManager.default.removeItem(at: url) }
                self.finishPhysicalAudioStart(switchToken)
                self.activeInputSwitchToken = nil
                self.isActiveInputSwitchPhysicalStopInProgress = false
                self.preserveActiveSegmentedJournalForRecovery()
                self.handleRecordingFailure(error)
            }
        }
    }

    @MainActor
    private func finishAfterInputSwitchStartFailure(
        _ error: Error,
        switchToken: UUID
    ) {
        guard activeInputSwitchToken == switchToken, isRecording else { return }
        activeInputSwitchToken = nil
        isActiveInputSwitchPhysicalStopInProgress = false
        let issue = userIssue(
            for: error,
            fallbackCode: .recordingInputFailed
        )
        errorMessage = issue.record.presentation().compactMessage
        overlayManager.showRecordingNotice(
            localizedCatalogString("Failed to switch audio input. Saving the recorded audio."),
            severity: .error,
            reminderFrame: meetingReminderOverlayManager.visibleOverlayFrame
        )
        stopAndTranscribe()
    }

    /// Non-prompting permission check for switching to an input mid-recording.
    /// Unlike ensureRecordingInputAccess(for:) this has no side effects (no
    /// prompts, no error UI, no session-state resets).
    private func canAccessRecordingInput(_ inputID: String) -> Bool {
        let microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            return microphoneGranted && hasScreenCapturePermission()
        }
        if AudioInputDevice.isSystemAudio(inputID) {
            return hasScreenCapturePermission()
        }
        return microphoneGranted
    }

    private func recordingInputAccessErrorMessage(for inputID: String) -> String {
        let tail = "Recording continues on the current input."
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            return "Couldn't switch input: Microphone + System Audio needs Microphone and Screen & System Audio Recording access (System Settings > Privacy & Security). \(tail)"
        }
        if AudioInputDevice.isSystemAudio(inputID) {
            return "Couldn't switch input: System Audio needs Screen & System Audio Recording access (System Settings > Privacy & Security). \(tail)"
        }
        return "Couldn't switch input: Microphone access is required (System Settings > Privacy & Security). \(tail)"
    }

    /// Short, single-line variant for the recording overlay pill, which only has
    /// room for a brief notice. Full guidance lives in the menu-bar message.
    private func recordingInputAccessNotice(for inputID: String) -> String {
        if AudioInputDevice.isSystemDefaultAndSystemAudio(inputID) {
            return "Mic + Screen Recording needed to switch"
        }
        if AudioInputDevice.isSystemAudio(inputID) {
            return "Screen Recording needed to switch"
        }
        return "Microphone access needed to switch"
    }

    /// Audio source choices shown in the recording overlay's input switcher.
    /// Limited to the source modes — the meaningful mid-recording choice — rather
    /// than the full hardware microphone list.
    @MainActor
    private func recordingOverlayInputOptions() -> [RecordingOverlayInputOption] {
        let usesSystemDefault = selectedMicrophoneDeviceID
            == AudioInputDevice.defaultMicrophoneID
        let microphoneName = usesSystemDefault
            ? "Microphone"
            : selectedMicrophoneDisplayName()
        let combinedName = usesSystemDefault
            ? AudioRecordingSource.microphoneAndSystemAudio.titleKey
            : localizedCatalogFormat("%@ + System Audio", microphoneName)
        return AudioRecordingSource.allCases.map { source in
            let name: String
            let isStaticQuillName: Bool
            switch source {
            case .microphone:
                name = microphoneName
                isStaticQuillName = usesSystemDefault
            case .systemAudio:
                name = source.titleKey
                isStaticQuillName = true
            case .microphoneAndSystemAudio:
                name = combinedName
                isStaticQuillName = usesSystemDefault
            }
            return RecordingOverlayInputOption(
                id: source.id,
                name: name,
                isStaticQuillName: isStaticQuillName,
                isEnabled: isAudioSourceSelectable(source)
            )
        }
    }

    @MainActor
    private func refreshOverlayInputOptions() {
        overlayManager.updateInputOptions(
            recordingOverlayInputOptions(),
            selectedID: selectedAudioSourceID
        )
    }

    @MainActor
    private func synchronizeHistoryPersistenceState() {
        applyHistoryWorkflowState(
            historyWorkflow.synchronize(activeStore: pipelineHistoryStore)
        )
    }

    /// Like `requireAvailableHistoryForMutation`, for work the person
    /// didn't start (#832): a rejection shows no error.
    @MainActor
    private func historyAcceptsBackgroundMutation() -> Bool {
        synchronizeHistoryPersistenceState()
        if case .accepted = HistoryWorkflowAdmission.mutation(state: historyWorkflow.state) {
            return true
        }
        return false
    }

    @MainActor
    @discardableResult
    private func requireAvailableHistoryForMutation() -> Bool {
        synchronizeHistoryPersistenceState()
        switch HistoryWorkflowAdmission.mutation(
            state: historyWorkflow.state
        ) {
        case .accepted:
            return true
        case .rejected(.archiveTransitionInProgress):
            errorMessage = localizedCatalogString(
                "Archiving recording history is still in progress."
            )
        case .rejected(.recoveryOperationInProgress):
            errorMessage = localizedCatalogString(
                "History recovery is still in progress."
            )
        default:
            errorMessage = historyUnavailableMessage
        }
        return false
    }

    @MainActor
    @discardableResult
    func archiveOldHistoryAndStartFresh(
        postAction: HistoryArchivePostAction = .startFresh
    ) -> Bool {
        synchronizeHistoryPersistenceState()
        let result = historyWorkflow.requestArchive(
            context: historyWorkflowAdmissionContext(),
            currentStore: pipelineHistoryStore,
            postAction: postAction
        )
        if result == .rejected(.applicationBusy) {
            errorMessage = localizedCatalogString(
                "Finish the current recording or transcription before archiving history."
            )
        } else if result == .rejected(.historyUnavailable) {
            errorMessage = historyUnavailableMessage
        }
        return result == .accepted
    }

    @MainActor
    func clearPipelineHistory() {
        guard requireAvailableHistoryForMutation() else { return }
        // A recording being recovered again would add its note back.
        guard recoveringRecordingIDs.isEmpty else {
            errorMessage = localizedCatalogString(
                "Wait for the recording recovery to finish, then try again."
            )
            return
        }
        let historyIDs = pipelineHistory.map(\.id)
        let unrecoveredRecordingIDs = pipelineHistory
            .filter { $0.unrecoveredRecordingContext != nil }
            .map(\.id)
        for historyID in historyIDs {
            transcriptionRetryWorkflow.cancel(noteID: historyID)
            cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
                historyID: historyID,
                store: cloudTranscriptionJobStore
            )
        }
        let markedRecordingIDs = markUnrecoveredRecordingPiecesDiscarded(
            recordingIDs: unrecoveredRecordingIDs
        )
        do {
            let removedStoredFiles = try pipelineHistoryStore.clearAll(
                requiresDurableStore: true,
                beforeDeleting: { assets in
                    for asset in assets {
                        cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
                            historyID: asset.historyID,
                            store: cloudTranscriptionJobStore
                        )
                    }
                }
            )
            pipelineHistory = []
            recentlyDeletedNotes = []
            dismissedNoticesByNoteID = [:]
            unchangedRetranscriptions = [:]
            noticeDismissalsByNoteID = [:]
            unchangedMeetingSummaries = [:]
            workflowUnchangedMeetingSummaries = [:]
            for removedAssets in removedStoredFiles {
                cleanupDeletedPipelineHistoryAssets(
                    removedAssets,
                    survivingHistory: []
                )
            }
            transcriptionRetryWorkflow.forgetAll()
            meetingSummaryWorkflow.forgetAll()
            forgetMeetingSummarySourceFingerprints()
            forgetAllWarningBannerState()
            discardUnrecoveredRecordingPieces(recordingIDs: unrecoveredRecordingIDs)
        } catch {
            unmarkUnrecoveredRecordingPiecesDiscarded(recordingIDs: markedRecordingIDs)
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to clear run history"), providerDetail: error.localizedDescription)
        }
    }

    @MainActor
    func deleteHistoryEntry(id: UUID) {
        // A note being recovered again, or the note of the recording in
        // progress, can't be deleted yet.
        guard !recoveringRecordingIDs.contains(id), !isRecordingInProgress(noteID: id) else { return }
        // Mark the pieces first: if the app quits or stops before they are
        // removed, the next launch removes them instead of bringing the
        // note back.
        let markedRecordingIDs = pipelineHistory.contains {
            $0.id == id && $0.unrecoveredRecordingContext != nil
        } ? markUnrecoveredRecordingPiecesDiscarded(recordingIDs: [id]) : []
        guard let removed = removeHistoryEntryRecord(id: id) else {
            unmarkUnrecoveredRecordingPiecesDiscarded(recordingIDs: markedRecordingIDs)
            return
        }
        if let deletedAssets = removed.assets {
            cleanupDeletedPipelineHistoryAssets(deletedAssets)
        }
        // Pieces of an unrecovered recording go with its note, so startup
        // does not bring the note back.
        if removed.item.unrecoveredRecordingContext != nil {
            discardUnrecoveredRecordingPieces(recordingIDs: [id])
        }
    }

    /// Moves notes from the list to Recently Deleted and tears down their
    /// in-memory state (retry, cloud session, summary workflow, banners)
    /// right away. Their rows and files stay for 30 days (until Restore,
    /// Delete Now, or the purge). Notes that are still recording or
    /// processing are skipped: their running work would outlive the note,
    /// so they use `deleteHistoryEntry(id:)` instead.
    @MainActor
    @discardableResult
    func moveHistoryEntriesToRecentlyDeleted(ids: [UUID]) -> NoteBulkDeletionResult {
        var result = NoteBulkDeletionResult()
        for id in ids {
            guard pipelineHistory.contains(where: { $0.id == id }) else { continue }
            guard canMoveHistoryEntryToRecentlyDeleted(id: id) else {
                result.skippedIDs.append(id)
                continue
            }
            guard markHistoryEntryDeleted(id: id) != nil else {
                result.failedIDs.append(id)
                continue
            }
            result.deletedIDs.append(id)
        }
        return result
    }

    /// Deletes notes the user confirmed in one dialog. Notes of recordings
    /// that could not be recovered are deleted for good, with their pieces;
    /// the rest move to Recently Deleted.
    @MainActor
    @discardableResult
    func deleteConfirmedHistoryEntries(ids: [UUID]) -> NoteBulkDeletionResult {
        let unrecoveredIDs = Set(pipelineHistory.filter {
            ids.contains($0.id) && $0.unrecoveredRecordingContext != nil
        }.map(\.id))
        var immediate = NoteBulkDeletionResult()
        for id in ids where unrecoveredIDs.contains(id) {
            guard !recoveringRecordingIDs.contains(id) else {
                immediate.skippedIDs.append(id)
                continue
            }
            deleteHistoryEntry(id: id)
            if pipelineHistory.contains(where: { $0.id == id }) {
                immediate.failedIDs.append(id)
            } else {
                immediate.deletedIDs.append(id)
            }
        }
        let settledIDs = ids.filter { !unrecoveredIDs.contains($0) }
        var result = settledIDs.isEmpty
            ? NoteBulkDeletionResult()
            : moveHistoryEntriesToRecentlyDeleted(ids: settledIDs)
        result.deletedIDs = immediate.deletedIDs + result.deletedIDs
        result.failedIDs = immediate.failedIDs + result.failedIDs
        result.skippedIDs = immediate.skippedIDs + result.skippedIDs
        return result
    }

    @MainActor
    func moveHistoryEntryToRecentlyDeleted(id: UUID) {
        guard canMoveHistoryEntryToRecentlyDeleted(id: id) else { return }
        moveHistoryEntriesToRecentlyDeleted(ids: [id])
    }

    /// Whether the note is settled, so it can move to Recently Deleted.
    @MainActor
    func canMoveHistoryEntryToRecentlyDeleted(id: UUID) -> Bool {
        guard let item = pipelineHistory.first(where: { $0.id == id }) else { return false }
        // An unrecovered recording's journal is removed with its note after
        // a confirmation; Recently Deleted would keep the note while its
        // journal can bring it back on the next launch.
        guard item.unrecoveredRecordingContext == nil else { return false }
        return transcriptStatus(for: item, retrying: retryingItemIDs, stoppedCloud: stoppedCloudTranscriptionIDs)
            .joinsSelection(isMakingSummary: meetingSummaryGeneratingNoteIDs.contains(id))
    }

    /// The note is being recorded, or saved after a record-only stop. Its
    /// toolbar is hidden (#690); the recorder panel takes its place.
    @MainActor
    func isRecordingNote(noteID: UUID) -> Bool {
        currentRecordingLiveNoteID == noteID || pendingAudioOnlyStopIDs.contains(noteID)
    }

    /// Stops making a summary (#690). The run's result is dropped as stale,
    /// so the previous summary, if any, stays and no failure is recorded.
    @MainActor
    func cancelMeetingSummary(noteID: UUID) {
        // The model request stops too, even if the note view that started
        // it was rebuilt since.
        meetingSummaryGenerationTasks.removeValue(forKey: noteID)?.cancel()
        invalidateMeetingSummaryWork(noteID: noteID)
    }

    /// The summary run for each note, so Cancel Summary can stop it.
    private var meetingSummaryGenerationTasks: [UUID: Task<MeetingSummaryWorkflowOutcome, Never>] = [:]

    /// Whether this note still belongs to a recording or its transcription:
    /// the recording in progress (plain or live), or a stopped recording
    /// whose transcript isn't saved yet. Deleting it would bring it back
    /// when that work saves (#437). A note left in the recording state by
    /// a crash has no such work, so it can still be deleted, even while
    /// another recording runs.
    @MainActor
    func isRecordingInProgress(noteID: UUID) -> Bool {
        if currentRecordingLiveNoteID == noteID { return true }
        // A record-only stop saves the note without a transcription job.
        if pendingAudioOnlyStopIDs.contains(noteID) { return true }
        return activeTranscriptionJobs.values.contains(where: {
            $0.id == noteID || $0.liveNoteID == noteID
        })
    }

    /// Moves a settled note to Recently Deleted and tears down its in-memory
    /// state (retry, cloud session, summary workflow, banners). Its row and
    /// files stay.
    @MainActor
    private func markHistoryEntryDeleted(id: UUID) -> PipelineHistoryItem? {
        guard requireAvailableHistoryForMutation(),
              !recoveringRecordingIDs.contains(id),
              !isRecordingInProgress(noteID: id),
              let index = pipelineHistory.firstIndex(where: { $0.id == id }) else { return nil }
        let item = pipelineHistory[index]
        do {
            let deleted = try pipelineHistoryStore.setDeletedAt(Date(), id: id)
            pipelineHistory.remove(at: index)
            recentlyDeletedNotes.insert(deleted, at: 0)
            transcriptionRetryWorkflow.cancel(noteID: id)
            cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
                historyID: id,
                store: cloudTranscriptionJobStore
            )
            meetingSummaryWorkflow.forget(noteID: id)
            forgetMeetingSummarySourceFingerprints(noteID: id)
            forgetWarningBannerState(for: id)
            return item
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to delete run history entry"), providerDetail: error.localizedDescription)
            return nil
        }
    }

    @MainActor
    /// Removes the row and tears down the note's in-memory state (retry,
    /// cloud session, summary workflow, banners).
    private func removeHistoryEntryRecord(
        id: UUID
    ) -> (item: PipelineHistoryItem, assets: DeletedPipelineHistoryAssets?)? {
        guard requireAvailableHistoryForMutation(),
              !recoveringRecordingIDs.contains(id),
              !isRecordingInProgress(noteID: id),
              let index = pipelineHistory.firstIndex(where: { $0.id == id }) else { return nil }
        let item = pipelineHistory[index]
        transcriptionRetryWorkflow.cancel(noteID: id)
        cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
            historyID: id,
            store: cloudTranscriptionJobStore
        )
        do {
            let deletedAssets = try pipelineHistoryStore.delete(
                id: id,
                requiresDurableStore: true,
                beforeDeleting: { assets in
                    cloudTranscriptionHistoryCoordinator.cancelAndInvalidate(
                        historyID: assets.historyID,
                        store: cloudTranscriptionJobStore
                    )
                }
            )
            pipelineHistory.remove(at: index)
            meetingSummaryWorkflow.forget(noteID: id)
            forgetMeetingSummarySourceFingerprints(noteID: id)
            forgetWarningBannerState(for: id)
            return (item, deletedAssets)
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to delete run history entry"), providerDetail: error.localizedDescription)
            return nil
        }
    }

    /// Marks unrecovered recordings' pieces as discarded before their notes
    /// are deleted. Returns the IDs whose marker this call wrote, so a
    /// failed deletion takes back only those.
    @MainActor
    private func markUnrecoveredRecordingPiecesDiscarded(
        recordingIDs: [UUID]
    ) -> [UUID] {
        recordingIDs.filter { recordingID in
            do {
                return try recordingJournalStore.markDiscarded(recordingID: recordingID)
            } catch {
                print("Failed to mark the pieces of an unrecovered recording for removal")
                return false
            }
        }
    }

    @MainActor
    private func unmarkUnrecoveredRecordingPiecesDiscarded(recordingIDs: [UUID]) {
        for recordingID in recordingIDs {
            do {
                try recordingJournalStore.unmarkDiscarded(recordingID: recordingID)
            } catch {
                // The note stays, but the next launch would remove its
                // pieces; there's no safer fallback than reporting it.
                print("Failed to take back the removal mark of an unrecovered recording's pieces")
            }
        }
    }

    /// Removes the journals left by recordings that could not be recovered,
    /// once their notes are deleted, so startup does not bring them back.
    /// The file work runs on the journal queue; Recover Again runs on its
    /// own queue, so a long rebuild doesn't hold it up.
    @MainActor
    private func discardUnrecoveredRecordingPieces(recordingIDs: [UUID]) {
        guard !recordingIDs.isEmpty else { return }
        let journalStore = recordingJournalStore
        // Stitched audio is removed only when no remaining note uses it.
        let referencedAudioFileNames: Set<String>? =
            pipelineHistoryStore.availability == .ready
                ? Set(pipelineHistoryStore.loadAllHistory().compactMap(\.audioFileName))
                : nil
        let removableStitchedAudioURLs = recordingIDs
            .map { journalStore.permanentURL(recordingID: $0) }
            .filter {
                referencedAudioFileNames?.contains($0.lastPathComponent) == false
            }
        let removalGroup = recordingPieceRemovalGroup
        removalGroup.enter()
        recordingJournalFinalizationQueue.async {
            defer { removalGroup.leave() }
            for recordingID in recordingIDs {
                do {
                    try journalStore.discardInflightRecording(
                        recordingID: recordingID
                    )
                } catch {
                    print("Failed to delete the pieces of an unrecovered recording")
                }
            }
            for url in removableStitchedAudioURLs {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    /// Waits up to `timeout` for pending piece removals. Called when the app
    /// quits; returns false if removals were still running.
    @discardableResult
    func waitForPendingRecordingPieceRemovals(
        timeout: TimeInterval = 2
    ) -> Bool {
        recordingPieceRemovalGroup.wait(timeout: .now() + timeout) == .success
    }

    /// Whether Recover Again can run for this note now. It stays locked
    /// while recording, while the same note is being recovered, and while
    /// transcript work runs for it (`hasTranscriptWork`).
    @MainActor
    func canRecoverRecordingAgain(_ item: PipelineHistoryItem) -> Bool {
        item.unrecoveredRecordingContext?.kind == .recoveryFailed
            && !isRecording
            && !recoveringRecordingIDs.contains(item.id)
            && !hasTranscriptWork(noteID: item.id)
    }

    /// Transcript work that runs for the note, or waits for its choice: a
    /// retry (a retranscription or Retry Post-processing), a result waiting
    /// to be compared, a first cloud transcription, or a cleanup. Recovering
    /// under it would start its bar over and let its result land on the
    /// recovered recording (#891). A retry started during the recovery
    /// still waits for it (#888).
    @MainActor
    func hasTranscriptWork(noteID: UUID) -> Bool {
        retryingItemIDs.contains(noteID)
            || transcriptionCandidates[noteID] != nil
            || transcriptionRetryWorkflow.state.candidateNoteIDs.contains(noteID)
            || cloudTranscriptionHistoryCoordinator.activeSession(historyID: noteID) != nil
            || postProcessingNoteIDs.contains(noteID)
    }

    /// Runs journal recovery again for one note's recording. The work runs
    /// off the main thread; `completion` reports whether the note now holds
    /// the recovered recording.
    @MainActor
    func recoverRecordingAgain(
        id: UUID,
        completion: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        guard requireAvailableHistoryForMutation(),
              let item = pipelineHistory.first(where: { $0.id == id }),
              canRecoverRecordingAgain(item) else { return }
        recoveringRecordingIDs.insert(id)
        sendNoteWork(.recoveringStarted, noteID: id)
        let journalStore = recordingJournalStore
        let historyStore = pipelineHistoryStore
        recordingRecoveryAgainQueue.async { [weak self] in
            // Stitching and journal checks stay off the main thread; only
            // the history change is applied on it.
            let inspection = RecordingJournalRecoveryExecutor(store: journalStore)
                .recover(recordingID: id)
                .map {
                    RecordingRecoveryHistory(
                        journalStore: journalStore,
                        historyStore: historyStore
                    ).inspect($0)
                }
            DispatchQueue.main.async {
                guard let self else { return }
                let didRecover = self.applyRecoveredAgain(
                    inspection,
                    recordingID: id,
                    journalStore: journalStore
                )
                self.recoveringRecordingIDs.remove(id)
                self.noteRecoveryEnded(noteID: id)
                completion(didRecover)
            }
        }
    }

    /// Recover Again ended. A retry that waited for the recovery starts
    /// now. A retry that ended meanwhile left its cleanup on the board
    /// (`noteRetriesChanged` skips a recovering note): it ends here, unless
    /// a cleanup still runs for the note (#888).
    @MainActor
    func noteRecoveryEnded(noteID: UUID) {
        guard noteWork(noteID).transcription == .recovering else { return }
        sendNoteWork(.transcriptionEnded, noteID: noteID)
        if retryingItemIDs.contains(noteID) {
            noteRetryStarted(noteID: noteID)
        } else if !postProcessingNoteIDs.contains(noteID) {
            sendNoteWork(.cleanupEnded, noteID: noteID)
        }
    }

    @MainActor
    private func applyRecoveredAgain(
        _ inspection: RecordingRecoveryInspection?,
        recordingID: UUID,
        journalStore: RecordingJournalStore
    ) -> Bool {
        guard let inspection,
              journalStore === recordingJournalStore,
              pipelineHistoryStore.availability == .ready else {
            return false
        }
        let recoveryAgainQueue = recordingRecoveryAgainQueue
        let outcome = RecordingRecoveryHistory(
            journalStore: journalStore,
            historyStore: pipelineHistoryStore
        ).apply(inspection, maxCount: maxPipelineHistoryCount) { emptyID in
            recoveryAgainQueue.async {
                try? journalStore.discardInflightRecording(recordingID: emptyID)
            }
        }
        var didRecover = false
        if case .recovered(let removedAssets) = outcome {
            for assets in removedAssets {
                cleanupDeletedPipelineHistoryAssets(assets)
            }
            didRecover = true
        }
        guard let stored = pipelineHistoryStore.loadAllHistory().first(where: {
            $0.id == recordingID
        }) else {
            pipelineHistory.removeAll { $0.id == recordingID }
            return didRecover
        }
        // The recovered placeholder becomes a recovered recording, as it
        // does at launch.
        let normalized = Self.normalizeInterruptedHistoryItem(stored)
        if normalized.postProcessingStatus != stored.postProcessingStatus {
            try? pipelineHistoryStore.update(normalized)
        }
        updatePipelineHistoryItem(normalized)
        return didRecover
    }

    /// Shows the folder that holds an unrecovered recording's pieces.
    @MainActor
    func openUnrecoveredRecordingFolder(id: UUID) {
        guard let item = pipelineHistory.first(where: { $0.id == id }),
              item.unrecoveredRecordingContext?.kind == .recoveryFailed else {
            return
        }
        let directory = recordingJournalStore.recordingDirectory(
            recordingID: id
        )
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    @MainActor
    func updateHistoryItemTitle(id: UUID, title: String) {
        guard requireAvailableHistoryForMutation(),
              let index = pipelineHistory.firstIndex(where: { $0.id == id }) else { return }
        let item = pipelineHistory[index]
        let normalizedTitle = NoteTitleResolver.normalizedCustomTitle(title)
        guard item.customTitle != normalizedTitle else { return }
        let updated = item.withCustomTitle(normalizedTitle)
        do {
            try pipelineHistoryStore.update(updated)
            pipelineHistory[index] = updated
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Failed to save note title"), providerDetail: error.localizedDescription)
        }
    }

    /// Deletes several notes through the single-note path, one at a time.
    /// Notes that are still recording or processing are skipped.
    @MainActor
    @discardableResult
    func deleteHistoryEntries(ids: [UUID]) -> NoteBulkDeletionResult {
        var result = NoteBulkDeletionResult()
        for id in ids {
            guard let item = pipelineHistory.first(where: { $0.id == id }) else { continue }
            guard transcriptStatus(for: item, retrying: retryingItemIDs, stoppedCloud: stoppedCloudTranscriptionIDs).isBulkSelectable else {
                result.skippedIDs.append(id)
                continue
            }
            deleteHistoryEntry(id: id)
            if pipelineHistory.contains(where: { $0.id == id }) {
                result.failedIDs.append(id)
            } else {
                result.deletedIDs.append(id)
            }
        }
        return result
    }

    @MainActor
    func meetingSummaryAvailability(
        for item: PipelineHistoryItem
    ) -> MeetingSummaryAvailability {
        if meetingSummaryGeneratingNoteIDs.contains(item.id) {
            return .generationInProgress
        }
        guard item.intent == .dictation else {
            return .transcriptUnavailable
        }
        if item.isIncompleteTranscription {
            return .transcriptionInProgress
        }
        guard item.machineStatus == .completed else {
            return .transcriptUnavailable
        }
        guard !meetingSummarySource(for: item).normalizedTranscript.isEmpty else {
            return .transcriptUnavailable
        }
        guard !disableMeetingSummary else {
            return .featureDisabled
        }
        guard isAIProcessingBackendReady(for: .meetingSummary) else {
            return .modelUnavailable
        }
        return .available
    }

    /// Whether the note's transcript changed after this summary was made;
    /// the Summary tab shows such a summary as stale.
    @MainActor
    func isMeetingSummaryStale(_ summary: MeetingSummaryEnvelope, for item: PipelineHistoryItem) -> Bool {
        summary.sourceFingerprint != meetingSummarySourceFingerprint(for: item)
    }

    /// The same as `isMeetingSummaryStale` without keeping the note's text,
    /// for one-off reads of notes that aren't on screen (MCP `get_note`).
    @MainActor
    func isMeetingSummaryStaleUncached(_ summary: MeetingSummaryEnvelope, for item: PipelineHistoryItem) -> Bool {
        summary.sourceFingerprint != meetingSummarySource(for: item).fingerprint
    }

    @MainActor
    func meetingSummarySource(
        for item: PipelineHistoryItem
    ) -> MeetingSummarySource {
        MeetingSummaryWorkflow.availabilitySource(for: item)
    }

    /// What the availability fingerprint hashes: the summary transcript and
    /// the calendar context. Compared byte for byte, since the fingerprint
    /// hashes UTF-8 bytes and String `==` treats NFC and NFD as equal.
    private struct MeetingSummarySourceKey: Equatable {
        let transcript: String
        let calendar: MeetingSummaryCalendarContext?

        init(_ source: MeetingSummarySource) {
            transcript = source.transcript
            calendar = source.calendar
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.transcript.utf8.elementsEqual(rhs.transcript.utf8)
                && sameBytes(lhs.calendar, rhs.calendar)
        }

        private static func sameBytes(_ lhs: MeetingSummaryCalendarContext?, _ rhs: MeetingSummaryCalendarContext?) -> Bool {
            switch (lhs, rhs) {
            case (nil, nil): return true
            case let (lhs?, rhs?):
                return lhs.title.utf8.elementsEqual(rhs.title.utf8)
                    && lhs.start == rhs.start && lhs.end == rhs.end
                    && lhs.attendees.count == rhs.attendees.count
                    && zip(lhs.attendees, rhs.attendees).allSatisfy { $0.utf8.elementsEqual($1.utf8) }
            default: return false
            }
        }
    }

    /// The last availability fingerprints, for the notes viewed most
    /// recently. Views read the fingerprint on every refresh, so it is
    /// hashed again only when what it hashes changed (#654). Only a few
    /// notes are kept, and a deleted note's entry is dropped with it.
    private var meetingSummarySourceFingerprints: [UUID: (key: MeetingSummarySourceKey, fingerprint: String)] = [:]
    private var meetingSummarySourceFingerprintOrder: [UUID] = []
    private static let meetingSummarySourceFingerprintLimit = 8

    /// `meetingSummarySource(for:).fingerprint`, reused while the note's
    /// summary transcript and calendar context are unchanged.
    @MainActor
    func meetingSummarySourceFingerprint(for item: PipelineHistoryItem) -> String {
        let source = meetingSummarySource(for: item)
        let key = MeetingSummarySourceKey(source)
        if meetingSummarySourceFingerprintOrder.last != item.id {
            meetingSummarySourceFingerprintOrder.removeAll { $0 == item.id }
            meetingSummarySourceFingerprintOrder.append(item.id)
        }
        if let cached = meetingSummarySourceFingerprints[item.id], cached.key == key {
            return cached.fingerprint
        }
        let fingerprint = source.fingerprint
        meetingSummarySourceFingerprints[item.id] = (key, fingerprint)
        while meetingSummarySourceFingerprintOrder.count > Self.meetingSummarySourceFingerprintLimit {
            meetingSummarySourceFingerprints.removeValue(forKey: meetingSummarySourceFingerprintOrder.removeFirst())
        }
        return fingerprint
    }

    private func forgetMeetingSummarySourceFingerprints(noteID: UUID) {
        meetingSummarySourceFingerprints.removeValue(forKey: noteID)
        meetingSummarySourceFingerprintOrder.removeAll { $0 == noteID }
    }

    private func forgetMeetingSummarySourceFingerprints() {
        meetingSummarySourceFingerprints.removeAll()
        meetingSummarySourceFingerprintOrder.removeAll()
    }

    /// How many notes' fingerprints are kept, for tests.
    var meetingSummarySourceFingerprintCountForTesting: Int { meetingSummarySourceFingerprints.count }

    @MainActor
    private func meetingSummaryWorkflowRequest(
        for item: PipelineHistoryItem
    ) -> MeetingSummaryWorkflowRequest {
        let backendKind: MeetingSummaryBackendKind =
            meetingSummaryBackendChoice.isLocal ? .local : .cloud
        return MeetingSummaryWorkflowRequest(
            noteID: item.id,
            initialItem: item,
            requestedOutputLanguage: meetingSummaryOutputLanguage,
            configuredBackendKind: backendKind,
            configuredModelID: meetingSummaryBackendChoice.modelID,
            providerHost: backendKind == .cloud
                ? URL(string: apiBaseURL)?.host
                : nil,
            generatorConfiguration: meetingSummaryGeneratorConfiguration()
        )
    }

    @MainActor
    private func meetingSummaryHistoryAccess()
        -> MeetingSummaryHistoryAccess
    {
        let store = pipelineHistoryStore
        return MeetingSummaryHistoryAccess(
            durability: { store.durability },
            item: { id in
                let history = store.loadAllHistory()
                guard store.availability == .ready else {
                    throw PipelineHistoryStoreError.storeUnavailable
                }
                return history.first(where: { $0.id == id })
            },
            persist: { item, requiresDurableStore in
                try store.update(
                    item,
                    requiresDurableStore: requiresDurableStore
                )
            }
        )
    }

    /// Makes a summary. With `asCandidate`, the result waits in
    /// `meetingSummaryCandidates` instead of replacing the saved summary.
    @MainActor
    func generateMeetingSummary(id: UUID, asCandidate: Bool = false) async throws {
        guard let startItem = pipelineHistory.first(where: { $0.id == id }) else {
            throw MeetingSummaryError.invalidInput
        }
        guard meetingSummaryAvailability(for: startItem) == .available else {
            throw MeetingSummaryError.invalidInput
        }

        var request = meetingSummaryWorkflowRequest(for: startItem)
        request.deliversCandidate = asCandidate
        // The names for the transcript being summarized, which a
        // retranscription or an edit may have just changed (#190).
        var usedLabels: NoteSpeakerLabels?
        let transcript = startItem.displayedTranscript
        request.speakerLabels = { [speakerLabels] in
            let labels = await speakerLabels.fittedLabels(for: id, transcript: transcript)
            usedLabels = labels?.isHidden == true ? nil : labels
            return usedLabels
        }
        // A new summary ends the "same summary" notice on every device.
        clearUnchangedMeetingSummary(noteID: id)
        let history = meetingSummaryHistoryAccess()
        let run = Task { @MainActor [meetingSummaryWorkflow] in
            await meetingSummaryWorkflow.generate(request: request, history: history)
        }
        meetingSummaryGenerationTasks[id] = run
        let outcome = await withTaskCancellationHandler {
            await run.value
        } onCancel: {
            run.cancel()
        }
        if meetingSummaryGenerationTasks[id] == run {
            meetingSummaryGenerationTasks.removeValue(forKey: id)
        }
        switch outcome {
        case .verifiedSuccess, .unverifiedSuccess:
            let speakers = usedLabels?.summarySpeakers
            if meetingSummaryCandidates[id] != nil {
                candidateSummarySpeakers[id] = speakers
            } else {
                speakerLabels.summaryMade(id, speakers: speakers)
            }
            return
        case .invalidInput:
            throw MeetingSummaryError.invalidInput
        case .sourceChanged:
            throw MeetingSummaryError.sourceChanged
        case .generationFailed(let error):
            throw error
        case .persistenceFailed:
            throw QuillUserIssueError.historyPersistenceUnavailable()
        }
    }

    @MainActor
    func consumeMeetingSummaryPendingReveal(id: UUID) -> Bool {
        meetingSummaryWorkflow.consumePendingReveal(noteID: id)
    }

    @MainActor
    func setMeetingSummaryActionCompleted(
        noteID: UUID,
        actionID: UUID,
        isCompleted: Bool
    ) throws {
        guard requireAvailableHistoryForMutation(),
              let noteIndex = pipelineHistory.firstIndex(
            where: { $0.id == noteID }
        ), var envelope = pipelineHistory[noteIndex].meetingSummary,
        let actionIndex = envelope.content.actionItems.firstIndex(
            where: { $0.id == actionID }
        ) else {
            throw MeetingSummaryError.invalidInput
        }

        envelope.content.actionItems[actionIndex].isCompleted = isCompleted
        let updated = pipelineHistory[noteIndex].withMeetingSummary(envelope)
        try pipelineHistoryStore.update(updated)
        pipelineHistory[noteIndex] = updated
    }

    /// Saves text the person edited on the Summary tab (#262). Unchanged
    /// text saves nothing, and action completion stays as saved.
    @MainActor
    func updateMeetingSummaryContent(
        noteID: UUID,
        content: MeetingSummaryContent
    ) throws {
        guard requireAvailableHistoryForMutation(),
              let noteIndex = pipelineHistory.firstIndex(
            where: { $0.id == noteID }
        ), let envelope = pipelineHistory[noteIndex].meetingSummary,
        !meetingSummaryGeneratingNoteIDs.contains(noteID) else {
            throw MeetingSummaryError.invalidInput
        }
        guard let edited = envelope.applyingEdit(content, at: Date()) else { return }
        let updated = pipelineHistory[noteIndex].withMeetingSummary(edited)
        try pipelineHistoryStore.update(updated)
        pipelineHistory[noteIndex] = updated
        // An edited summary no longer is the one that came back unchanged.
        meetingSummaryWorkflow.dismissUnchangedSummary(noteID: noteID)
        clearUnchangedMeetingSummary(noteID: noteID)
    }

    /// Saves the waiting new summary in place of the current one, keeping
    /// which actions are done. A candidate made from an older transcript is
    /// dropped instead.
    @MainActor
    func acceptMeetingSummaryCandidate(noteID: UUID) throws {
        guard requireAvailableHistoryForMutation(),
              let candidate = meetingSummaryCandidates[noteID],
              let noteIndex = pipelineHistory.firstIndex(where: { $0.id == noteID }) else {
            throw MeetingSummaryError.invalidInput
        }
        let current = pipelineHistory[noteIndex]
        guard candidate.envelope.sourceFingerprint
                == meetingSummarySource(for: current).fingerprint else {
            meetingSummaryWorkflow.discardCandidate(noteID: noteID)
            throw MeetingSummaryError.sourceChanged
        }
        let updated = current
            .withMeetingSummary(
                candidate.envelope.preservingCompletion(from: current.meetingSummary)
            )
            .withMeetingSummaryAttempt(candidate.attempt)
        do {
            try pipelineHistoryStore.update(updated, requiresDurableStore: true)
        } catch {
            throw QuillUserIssueError.historyPersistenceUnavailable()
        }
        pipelineHistory[noteIndex] = updated
        meetingSummaryWorkflow.discardCandidate(noteID: noteID)
        speakerLabels.summaryMade(noteID, speakers: candidateSummarySpeakers.removeValue(forKey: noteID))
    }

    /// Keeps the current summary and drops the waiting new one.
    @MainActor
    func discardMeetingSummaryCandidate(noteID: UUID) {
        meetingSummaryWorkflow.discardCandidate(noteID: noteID)
    }

    /// Drops the note's running or waiting summary work, and its "same
    /// summary" notice on every device, which no longer describes it.
    @MainActor
    private func invalidateMeetingSummaryWork(noteID: UUID) {
        meetingSummaryWorkflow.invalidate(noteID: noteID)
        clearUnchangedMeetingSummary(noteID: noteID)
    }

    @MainActor
    func dismissUnchangedMeetingSummaryNotice(noteID: UUID) {
        meetingSummaryWorkflow.dismissUnchangedSummary(noteID: noteID)
        clearUnchangedMeetingSummary(noteID: noteID)
    }

    /// Saves the "same summary" notice for this note so every device shows
    /// it (#745). Like the transcript's, a notice that couldn't be saved
    /// isn't shown.
    @MainActor
    private func setUnchangedMeetingSummary(_ marker: NoteUnchangedSummaryRegeneration, noteID: UUID) {
        guard (try? pipelineHistoryStore.setUnchangedSummaryRegeneration(marker, id: noteID)) != nil else { return }
        unchangedMeetingSummaries[noteID] = marker
    }

    /// Ends the "same summary" notice on every device: dismissed, the
    /// summary edited or deleted, a new summary started, or the transcript
    /// changed. The store decides whether there is one to end, so a marker
    /// from another device ends too.
    @MainActor
    private func clearUnchangedMeetingSummary(noteID: UUID) {
        guard (try? pipelineHistoryStore.clearUnchangedSummaryRegeneration(id: noteID)) != nil else { return }
        unchangedMeetingSummaries.removeValue(forKey: noteID)
    }

    /// Puts back the summary the model generated, keeping which actions
    /// are done.
    @MainActor
    func revertMeetingSummaryToOriginal(noteID: UUID) throws {
        guard requireAvailableHistoryForMutation(),
              let noteIndex = pipelineHistory.firstIndex(
            where: { $0.id == noteID }
        ), let reverted = pipelineHistory[noteIndex].meetingSummary?
            .revertedToOriginal() else {
            throw MeetingSummaryError.invalidInput
        }
        let updated = pipelineHistory[noteIndex].withMeetingSummary(reverted)
        try pipelineHistoryStore.update(updated)
        pipelineHistory[noteIndex] = updated
    }

    /// Deletes the note's summary for good: the dialog said so first, as on
    /// the iPhone.
    @MainActor
    func deleteMeetingSummary(noteID: UUID) throws {
        guard requireAvailableHistoryForMutation(),
              let noteIndex = pipelineHistory.firstIndex(
            where: { $0.id == noteID }
        ) else {
            throw MeetingSummaryError.invalidInput
        }
        let existing = pipelineHistory[noteIndex]
        let hasSavedSummary = existing.meetingSummary != nil
        let hasCurrentHardFailure = existing.meetingSummaryAttempt?.outcome == .failed
            && existing.meetingSummaryAttempt?.isCurrent(
                for: meetingSummarySource(for: existing)
            ) == true
        guard hasSavedSummary || hasCurrentHardFailure else {
            throw MeetingSummaryError.invalidInput
        }

        let updated = existing
            .withMeetingSummary(nil)
            .withMeetingSummaryAttempt(nil)
        do {
            try pipelineHistoryStore.update(
                updated,
                requiresDurableStore: true
            )
        } catch {
            throw QuillUserIssueError.historyPersistenceUnavailable()
        }
        pipelineHistory[noteIndex] = updated
        invalidateMeetingSummaryWork(noteID: noteID)
    }

    @MainActor
    func updateTranscript(id: UUID, text: String) {
        guard requireAvailableHistoryForMutation(),
              let item = pipelineHistory.first(where: { $0.id == id }) else { return }
        // An empty edited transcript means "show the original" across the
        // app and on other devices, so clearing the text (only spaces or line
        // breaks left) clears the original too; otherwise it comes back. The
        // iPhone follows the same rule (quill-universal-private#148).
        let edit = NoteTranscriptEdit(rawTranscript: item.rawTranscript, edit: text)
        let isCleared = edit.isCleared
        let text = edit.editedTranscript
        // Editing ends the "same transcript" notice for good, so going back
        // to that text later doesn't bring it back (#742).
        if let marker = unchangedRetranscriptions[id],
           !marker.matches(text.isEmpty ? item.rawTranscript : text) || isCleared {
            clearUnchangedRetranscription(noteID: id)
        }
        let replacementSpokenLanguage: SpokenLanguageResolution?
        switch item.spokenLanguage?.source {
        case _ where isCleared:
            // Nothing to infer from; the recording's language stays.
            replacementSpokenLanguage = item.spokenLanguage
        case .transcriptInferred, .unavailable:
            replacementSpokenLanguage = SpokenLanguageResolver.resolve(
                requestedLanguageCode: item.transcriptionLanguageCode,
                engineLanguageCode: nil,
                transcript: text
            )
        case .configured, .engineDetected:
            replacementSpokenLanguage = item.spokenLanguage
        case nil:
            replacementSpokenLanguage = nil
        }
        let updated = item.copying(
            meetingSummaryJSON: item.meetingSummaryJSON,
            spokenLanguageCode: replacementSpokenLanguage?.languageCode,
            spokenLanguageResolution: replacementSpokenLanguage?.source,
            meetingSummaryAttempt: item.meetingSummaryAttempt,
            customTitle: item.customTitle,
            postProcessedTranscript: text,
            rawTranscript: edit.rawTranscript
        )
        do {
            // Clearing removes the original, so it needs the durable store.
            try pipelineHistoryStore.update(updated, requiresDurableStore: isCleared)
            // 파일에도 동기화해서 앱 재시작 후 폴백 로딩 시에도 일관성 유지.
            // Only after the store saved. A cleared note whose file can't be
            // emptied loses the file instead, or its old text would come
            // back when the note is opened.
            if let fileName = item.transcriptFileName {
                let fileURL = storageLayout.transcriptDirectory.appendingPathComponent(fileName)
                do {
                    try text.write(to: fileURL, atomically: true, encoding: .utf8)
                } catch where isCleared {
                    try? FileManager.default.removeItem(at: fileURL)
                } catch {}
            }
            if let index = pipelineHistory.firstIndex(where: { $0.id == id }) {
                pipelineHistory[index] = updated
            }
            transcriptionRetryWorkflow.invalidate(noteID: id)
            invalidateMeetingSummaryWork(noteID: id)
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Failed to save transcript edit"), providerDetail: error.localizedDescription)
        }
    }

    @MainActor
    func importAudioFile(_ fileURL: URL, mode: NoteBrowserTranscriptionMode) {
        guard requireAvailableHistoryForMutation() else { return }
        importAudioFile(fileURL, choice: preferredAudioImportChoice(for: mode))
    }

    @MainActor
    func importAudioFile(_ fileURL: URL, choice: TranscriptionBackendChoice) {
        importAudioFile(fileURL, choice: choice, recordingTime: nil, calendarEvent: nil, calendarDay: nil)
    }

    /// `recordingTime` comes from the file's embedded creation date, read as
    /// the time the recording ended (started, for Voice Memos); with it
    /// the note sits at its real recording time. `calendarEvent` is the event
    /// chosen in the import sheet. `onNoteAdded` runs once the imported note
    /// is in the list and linked to its transcription job.
    @MainActor
    func importAudioFile(
        _ fileURL: URL,
        choice: TranscriptionBackendChoice,
        recordingTime: AudioFileRecordingTime?,
        calendarEvent: CalendarEvent?,
        calendarDay: Date?,
        onNoteAdded: (@MainActor (UUID) -> Void)? = nil
    ) {
        guard requireAvailableHistoryForMutation() else { return }
        guard !choice.usesCloudAPI || hasTranscriptionAPIKey else {
            openProviderSettings()
            return
        }

        let configuration = AudioImportTaskConfiguration(
            transcriptionConfiguration: audioImportConfiguration(for: choice),
            transcriptionAPIKey: resolvedTranscriptionAPIKey,
            transcriptionAPIBaseURL: resolvedTranscriptionBaseURL,
            localWhisperPath: localWhisperPath,
            transcriptionLanguage: transcriptionLanguage,
            customVocabulary: customVocabulary,
            customSystemPrompt: customSystemPrompt,
            outputLanguage: outputLanguage,
            postProcessingEnabled: !disablePostProcessing,
            pressEnterCommandEnabled: isPressEnterVoiceCommandEnabled,
            nativeWhisperExecution: nativeWhisperExecutionSnapshot(for: choice),
            localAIExecution: localAITranscriptionExecutionSnapshot(for: choice),
            cloudDependencies: Self
                .audioImportCloudTranscriptionDependenciesFactory(),
            postProcessingService: makePostProcessingService()
        )
        let pickedModelID = Self.importPickedModelID(
            choice: choice,
            selected: currentNoteBrowserTranscriptionChoice,
            savedCloudModelID: resolvedStandardTranscriptionModelID
        )
        let jobID = UUID()
        let noteID = UUID()
        let startedAt = Date()
        let importContextSummary = AudioImportOptions.importContextSummary(for: fileURL.lastPathComponent)
        pendingAudioImportJobIDs.insert(jobID)
        let noteAssetStore = noteAssetStore

        Task { [weak self] in
            let savedAudioFile: SavedAudioFile
            do {
                savedAudioFile = try await noteAssetStore
                    .saveSecurityScopedAudio(from: fileURL)
            } catch {
                self?.pendingAudioImportJobIDs.remove(jobID)
                self?.errorMessage = localizedCatalogString("Unable to save the audio file. Check disk space or file permissions and try again.")
                return
            }
            guard let self else {
                try? noteAssetStore.deleteAudio(fileName: savedAudioFile.fileName)
                return
            }

            let calendarMatch = calendarEvent.map { event in
                event.match(
                    // Google's stays nil, as in every note so far (#929).
                    accountID: event.provider == .apple ? Self.appleCalendarAccountID : nil,
                    source: .importSelection,
                    titleState: .suggested
                )
            }
            let placeholder = PipelineHistoryItem(
                id: noteID,
                timestamp: recordingTime?.end ?? startedAt,
                recordingStartedAt: recordingTime?.start,
                recordingEndedAt: recordingTime?.end,
                calendarMatch: calendarMatch,
                rawTranscript: "",
                postProcessedTranscript: "",
                postProcessingPrompt: nil,
                systemPrompt: configuration.systemPrompt,
                contextSummary: importContextSummary,
                contextPrompt: nil,
                contextScreenshotDataURL: nil,
                contextScreenshotStatus: "No screenshot",
                postProcessingStatus: configuration.useLocalTranscription
                    ? "importing"
                    : PipelineHistoryItem.cloudTranscribingStatus,
                debugStatus: PipelineHistoryItem.importingDebugStatus,
                customVocabulary: configuration.customVocabulary,
                customSystemPrompt: configuration.customSystemPrompt,
                audioFileName: savedAudioFile.fileName,
                usedLocalTranscription: configuration.useLocalTranscription,
                usedContextCapture: false,
                usedPostProcessing: configuration.postProcessingEnabled,
                transcriptionLanguageCode: configuration.transcriptionLanguage.code,
                localTranscriptionModelID: configuration.historyLocalTranscriptionModelID,
                contextAppName: nil,
                contextBundleIdentifier: nil,
                contextWindowTitle: nil,
                customTitle: calendarEvent.map {
                    ImportCalendarTitle.title(for: $0, recording: recordingTime, chosenDay: calendarDay ?? $0.start)
                }
            )

            do {
                let removedStoredFiles = try self.appendPipelineHistoryItem(placeholder)
                for removedAssets in removedStoredFiles {
                    cleanupDeletedPipelineHistoryAssets(removedAssets)
                }
            } catch {
                self.pendingAudioImportJobIDs.remove(jobID)
                try? noteAssetStore.deleteAudio(fileName: savedAudioFile.fileName)
                let issue = self.userIssue(for: error)
                self.errorMessage = issue.record.presentation().compactMessage
                return
            }

            self.registerTranscriptionJob(
                id: jobID,
                startedAt: startedAt,
                sessionIntent: .dictation,
                sessionContext: nil,
                contextTask: nil,
                recordingStartedAt: recordingTime?.start,
                recordingEndedAt: recordingTime?.end,
                isImportedAudio: true
            )
            self.pendingAudioImportJobIDs.remove(jobID)
            self.updateTranscriptionJob(jobID) {
                $0.liveNoteID = noteID
                $0.audioFileName = savedAudioFile.fileName
                $0.usesPostProcessing = configuration.postProcessingEnabled
            }
            onNoteAdded?(noteID)
            let cloudExecutionContext = self.prepareCloudTranscriptionJob(
                historyID: noteID,
                usesJobStore: configuration.usesJobStore,
                reportsProgressFromStart: configuration.localAIExecution != nil,
                completionPolicy: TranscriptionCompletionSnapshot(
                    postProcessingEnabled: configuration.postProcessingEnabled,
                    outputLanguage: configuration.outputLanguage,
                    pressEnterCommandEnabled: configuration.pressEnterCommandEnabled
                ),
                pickedModelID: pickedModelID
            )

            let task = Task { [weak self] in
                guard let self else { return }
                let importedContext = AppContext(
                    appName: nil,
                    bundleIdentifier: nil,
                    windowTitle: nil,
                    selectedText: nil,
                    currentActivity: importContextSummary,
                    contextSystemPrompt: nil,
                    contextPrompt: nil,
                    screenshotDataURL: nil,
                    screenshotMimeType: nil,
                    screenshotError: "No screenshot"
                )
                do {
                    let transcriptionService = try configuration.makeTranscriptionService(
                        cloudExecutionContext: cloudExecutionContext
                    )
                    let transcription = try await self.withNativeWhisperFirstTranscriptionProgress(
                        noteID: noteID,
                        usesNativeWhisper: configuration.usesNativeWhisper
                    ) {
                        try await transcriptionService.transcribe(fileURL: savedAudioFile.fileURL)
                    }
                    try Task.checkCancellation()
                    let parsedTranscript = Self.parseTranscriptCommands(
                        from: transcription.text,
                        pressEnterCommandEnabled: configuration.pressEnterCommandEnabled
                    )
                    let stopSwitch = configuration.postProcessingEnabled
                        ? self.markTranscriptionJobPostProcessing(jobID)
                        : nil
                    let result = await Self.processTranscript(
                        parsedTranscript.transcript,
                        intent: .dictation,
                        context: importedContext,
                        postProcessingService: configuration.makePostProcessingService(),
                        precomputedMacros: self.precomputedMacros,
                        customVocabulary: configuration.customVocabulary,
                        customSystemPrompt: configuration.customSystemPrompt,
                        outputLanguage: configuration.outputLanguage,
                        spokenLanguage: transcription.spokenLanguage,
                        postProcessingEnabled: configuration.postProcessingEnabled,
                        stopSwitch: stopSwitch
                    )
                    try Task.checkCancellation()
                    guard isCurrentCloudTranscriptionExecution(
                        historyID: noteID,
                        context: cloudExecutionContext,
                        requiresCloudExecution: configuration.usesJobStore
                    ) else {
                        self.finishTranscriptionJob(jobID)
                        return
                    }
                    let processingStatus = result.userIssueRecord?.persistedStatus
                        ?? Self.statusMessage(
                            for: result.outcome,
                            parsedTranscript: parsedTranscript
                        )
                    let historySaved = self.recordPipelineHistoryEntry(
                        jobID: jobID,
                        rawTranscript: parsedTranscript.transcript,
                        postProcessedTranscript: result.finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
                        postProcessingPrompt: result.prompt,
                        systemPrompt: configuration.systemPrompt,
                        context: importedContext,
                        processingStatus: processingStatus,
                        intent: .dictation,
                        audioFileName: savedAudioFile.fileName,
                        useLocalTranscriptionOverride: configuration.useLocalTranscription,
                        localTranscriptionModelIDOverride: configuration.historyLocalTranscriptionModelID,
                        usedContextCaptureOverride: false,
                        usedPostProcessingOverride: configuration.postProcessingEnabled
                            && !Self.wasPostProcessingStopped(result.outcome),
                        transcriptionLanguageCodeOverride: configuration.transcriptionLanguage.code,
                        spokenLanguage: transcription.spokenLanguage,
                        customVocabularyOverride: configuration.customVocabulary,
                        customSystemPromptOverride: configuration.customSystemPrompt,
                        aiProcessingOutcome: result.aiProcessingOutcome,
                        transcriptionFinished: true
                    )
                    self.completeCloudTranscriptionHistory(
                        historyID: noteID,
                        context: cloudExecutionContext,
                        historySaved: historySaved
                    )
                    self.finishTranscriptionJob(jobID)
                } catch is CancellationError {
                    guard isCurrentCloudTranscriptionExecution(
                        historyID: noteID,
                        context: cloudExecutionContext,
                        requiresCloudExecution: configuration.usesJobStore
                    ) else {
                        self.finishTranscriptionJob(jobID)
                        return
                    }
                    self.finishCloudTranscriptionJob(
                        historyID: noteID,
                        context: cloudExecutionContext
                    )
                    self.finishTranscriptionJob(jobID)
                } catch {
                    let issue = self.userIssue(
                        for: error,
                        fallbackCode: configuration.useLocalTranscription
                            ? .localTranscriptionFailed
                            : .providerConfigurationInvalid,
                        modelID: configuration.useLocalTranscription
                            ? configuration.localTranscriptionModel.id
                            : configuration.transcriptionModel
                    )
                    guard !Task.isCancelled,
                          isCurrentCloudTranscriptionExecution(
                            historyID: noteID,
                            context: cloudExecutionContext,
                            requiresCloudExecution: configuration.usesJobStore
                          ) else {
                        self.finishTranscriptionJob(jobID)
                        return
                    }
                    self.finishCloudTranscriptionJob(
                        historyID: noteID,
                        context: cloudExecutionContext
                    )
                    self.recordPipelineHistoryEntry(
                        jobID: jobID,
                        rawTranscript: "",
                        postProcessedTranscript: "",
                        postProcessingPrompt: "",
                        systemPrompt: configuration.systemPrompt,
                        context: importedContext,
                        processingStatus: issue.persistedStatus,
                        intent: .dictation,
                        audioFileName: savedAudioFile.fileName,
                        useLocalTranscriptionOverride: configuration.useLocalTranscription,
                        localTranscriptionModelIDOverride: configuration.historyLocalTranscriptionModelID,
                        usedContextCaptureOverride: false,
                        usedPostProcessingOverride: configuration.postProcessingEnabled,
                        transcriptionLanguageCodeOverride: configuration.transcriptionLanguage.code,
                        customVocabularyOverride: configuration.customVocabulary,
                        customSystemPromptOverride: configuration.customSystemPrompt
                    )
                    self.finishTranscriptionJob(jobID)
                }
            }
            self.updateTranscriptionJob(jobID) { $0.task = task }
            self.installCloudTranscriptionTask(
                task,
                historyID: noteID,
                context: cloudExecutionContext
            )
        }
    }

    func storedAudioURL(for item: PipelineHistoryItem) -> URL? {
        noteAssetStore.storedAudioURL(for: item)
    }

    /// The note's audio file here, when it has any bytes: an empty file
    /// (a copy cut short) counts as no file, for playing, retranscribing,
    /// exporting and downloading alike.
    @MainActor
    func noteBrowserStoredAudioURL(for item: PipelineHistoryItem) -> URL? {
        storedAudioFile(for: item).usableURL
    }

    enum StoredAudioFile: Equatable {
        case missing
        /// The file is here with no bytes.
        case empty
        /// The file is here; a size that can't be read counts as bytes.
        case usable(URL)

        var usableURL: URL? {
            if case .usable(let url) = self { return url }
            return nil
        }
    }

    /// The note's audio file here, looked up once.
    @MainActor
    func storedAudioFile(for item: PipelineHistoryItem) -> StoredAudioFile {
        // A link is followed: its target is the file played (fileExists
        // follows it, so a link to nothing is missing).
        guard let url = storedAudioURL(for: item), FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path) else {
            return .usable(url)
        }
        return (attributes[.size] as? NSNumber)?.int64Value == 0 ? .empty : .usable(url)
    }

    /// The note's audio here, in iCloud, downloading, or out of reach.
    @MainActor
    func noteAudioState(for item: PipelineHistoryItem) -> NoteAudioState {
        let file = storedAudioFile(for: item)
        let isLocal = file.usableURL != nil
        let manifest = isLocal ? nil : pipelineHistoryStore.audioManifest(id: item.id)
        // This Mac was sending audio it no longer has: the file was lost
        // here, so it isn't on its way from another Mac.
        let lostHere = !isLocal && manifest == nil && pipelineHistoryStore.audioUploadKey(id: item.id) != nil
        // Only an empty file here, and nothing in iCloud: the note shows no
        // audio, rather than waiting for an upload that never comes (an
        // empty file isn't sent).
        let emptyHere = file == .empty && manifest == nil
        return noteAudioDownloader.state(
            noteID: item.id,
            hasAudio: item.audioFileName != nil && !lostHere && !emptyHere,
            isLocal: isLocal,
            manifest: manifest
        )
    }

    /// Downloads the note's audio from iCloud into its usual place; nil when
    /// it couldn't (the reason is in `noteAudioState`) or was cancelled.
    @MainActor
    func downloadNoteAudio(for item: PipelineHistoryItem) async -> URL? {
        // The note as it is now: the view's copy may predate a sync. A note
        // in Recently Deleted isn't listed, and keeps the copy it has.
        let item = pipelineHistory.first { $0.id == item.id } ?? item
        if let local = noteBrowserStoredAudioURL(for: item) {
            markNoteAudioUsed(item.id)
            return local
        }
        guard let destination = storedAudioURL(for: item),
              let manifest = pipelineHistoryStore.audioManifest(id: item.id) else { return nil }
        guard let url = await noteAudioDownloader.download(noteID: item.id, manifest: manifest, to: destination) else {
            return nil
        }
        // Deleted for good while it downloaded: the recording doesn't come back.
        guard pipelineHistoryStore.syncRecord(id: item.id) != nil else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        markNoteAudioUsed(item.id)
        return url
    }

    /// This Mac used the note's recording: transcribed it, downloaded it,
    /// or played it. The date stays on this Mac. A failed write is ignored:
    /// a missed stamp only means the recording may be removed a little
    /// earlier, and a note that is gone has nothing to stamp.
    @MainActor
    func markNoteAudioUsed(_ id: UUID, now: Date = Date()) {
        try? pipelineHistoryStore.setAudioLastUsedAt(now, id: id)
    }

    /// Downloads the recording of a note in the list or in Recently Deleted.
    /// False when the note isn't in either or the download didn't finish.
    /// A note that doesn't sync now (#843) may still be at work: recording,
    /// recovering, or transcribing writes or reads its file, so nothing is
    /// downloaded into it until it settles.
    @MainActor
    func downloadNoteAudio(noteID: UUID) async -> Bool {
        guard let item = pipelineHistory.first(where: { $0.id == noteID })
            ?? recentlyDeletedNotes.first(where: { $0.id == noteID }) else { return false }
        if !pipelineHistoryStore.isSyncable(id: noteID) {
            // Its own download running already is no other work.
            if !noteAudioDownloader.downloadingNotes.contains(noteID), isNoteAudioBusy(noteID) { return false }
            // Launch recovery and Recover Again write this file while the
            // recording's journal is here.
            if FileManager.default.fileExists(
                atPath: recordingJournalStore.recordingDirectory(recordingID: noteID).path
            ) { return false }
        }
        return await downloadNoteAudio(for: item) != nil
    }

    @MainActor
    func cancelNoteAudioDownload(for item: PipelineHistoryItem) {
        noteAudioDownloader.cancel(noteID: item.id)
    }

    @MainActor
    func noteBrowserRetryAvailability(
        for item: PipelineHistoryItem
    ) -> NoteBrowserRetryAvailability {
        noteBrowserRetryAvailability(for: item, audioState: noteAudioState(for: item))
    }

    /// The same, from an audio state the caller already read, so one
    /// render reads it once (#771).
    @MainActor
    func noteBrowserRetryAvailability(
        for item: PipelineHistoryItem,
        audioState: @autoclosure () -> NoteAudioState
    ) -> NoteBrowserRetryAvailability {
        guard let audioURL = noteBrowserStoredAudioURL(for: item) else {
            return audioState().isInICloud ? .needsDownload : .noAudio
        }
        let options = retryOptions(for: audioURL)
        // Transcription Off means record-only: a transcription the user starts
        // by hand asks which model to use instead of running the stored one.
        if transcriptionEnabled, let retryChoice = options.explicitRetryChoice {
            return options.isChoiceReady(retryChoice)
                ? .ready
                : .needsProviderConfiguration
        }
        return options.supportedChoices.isEmpty
            ? .needsModelSetup
            : .needsModelSelection
    }

    /// The model a retry runs: the one picked for this note, otherwise the
    /// selected model while transcription is on. Off never falls back to the
    /// stored model, and a model that can't transcribe the file is rejected.
    static func resolvedRetryChoice(
        picked: TranscriptionBackendChoice?,
        stored: TranscriptionBackendChoice?,
        transcriptionEnabled: Bool,
        supportedChoices: [TranscriptionBackendChoice]
    ) -> TranscriptionBackendChoice? {
        guard let choice = picked ?? (transcriptionEnabled ? stored : nil),
              supportedChoices.contains(choice) else { return nil }
        return choice
    }

    /// The models the transcription picker offers for this note's stored audio.
    @MainActor
    func noteBrowserRetryOptions(for item: PipelineHistoryItem) -> AudioImportOptions? {
        guard let audioURL = noteBrowserStoredAudioURL(for: item) else { return nil }
        return retryOptions(for: audioURL)
    }

    @MainActor
    private func retryOptions(for audioURL: URL) -> AudioImportOptions {
        let allowsOversizedCanonicalCloud = audioURL.pathExtension.lowercased()
            == "wav"
            && (try? CanonicalPCM16WAV.validateFile(at: audioURL)) != nil
        return AudioImportOptions(
            fileExtension: audioURL.pathExtension,
            currentChoice: currentNoteBrowserTranscriptionChoice,
            apiStandardModelID: resolvedStandardTranscriptionModelID,
            apiStandardModelIDs: standardAPIModelIDs,
            fileSizeBytes: Self.fileSizeBytes(for: audioURL),
            hasAPIKey: hasTranscriptionAPIKey,
            hasNativeLocalWhisperModel: hasNativeLocalWhisperModel,
            legacyLocalWhisperModels: installedLegacyLocalWhisperModels,
            localAIModels: audioImportLocalAIModels,
            nativeWhisperModelID: NativeWhisperModelCatalog.recommended.id,
            nativeWhisperDisplayName: NativeWhisperModelCatalog.recommended.displayName,
            allowsOversizedCanonicalCloud: allowsOversizedCanonicalCloud
        )
    }

    static func hasTranscriptText(_ item: PipelineHistoryItem) -> Bool {
        TranscriptionRetryWorkflow.hasTranscriptText(item)
    }

    enum TranscriptionCandidateAcceptance {
        case saved
        /// The transcript changed since the retry started; the new one was dropped.
        case staleDropped
        /// Saving failed; the candidate is still waiting.
        case failed
    }

    /// Saves the waiting new transcript in place of the current one.
    @MainActor
    @discardableResult
    func acceptTranscriptionCandidate(noteID: UUID) -> TranscriptionCandidateAcceptance {
        guard requireAvailableHistoryForMutation() else { return .failed }
        switch transcriptionRetryWorkflow.acceptCandidate(
            noteID: noteID,
            runtime: transcriptionRetryWorkflowRuntime()
        ) {
        case .succeeded, .fallback:
            return .saved
        case .stale:
            return .staleDropped
        case .persistenceFailed(let issue):
            errorMessage = issue.presentation().compactMessage
            return .failed
        case .failed, .cancelled, .candidateReady:
            return .failed
        }
    }

    /// Keeps the current transcript and drops the waiting new one.
    @MainActor
    func discardTranscriptionCandidate(noteID: UUID) {
        transcriptionRetryWorkflow.discardCandidate(noteID: noteID)
    }

    @MainActor
    func retryTranscription(item: PipelineHistoryItem) {
        retryTranscription(item: item, choice: nil)
    }

    /// Retries with the selected model, or with `choice` from the picker. A
    /// picked model is used for this note only; settings stay unchanged.
    /// `comparesFirst`: the Note Browser shows a retried transcript next to
    /// the current one before saving it (#457). Retries started elsewhere,
    /// such as the Settings history list, save directly as before.
    @MainActor
    func retryTranscription(
        item: PipelineHistoryItem,
        choice: TranscriptionBackendChoice?,
        comparesFirst: Bool = false
    ) {
        guard requireAvailableHistoryForMutation() else { return }
        guard !retryingItemIDs.contains(item.id) else { return }
        // A retry without a pick continues a saved one-time job on the model
        // picked for this note, like a resume after a relaunch (#784).
        let choice = choice ?? savedJobPickedChoice(for: item)
        if let choice {
            guard noteBrowserRetryOptions(for: item)?.isChoiceReady(choice) == true else { return }
        } else {
            guard noteBrowserRetryAvailability(for: item) == .ready else { return }
        }

        do {
            var request = try transcriptionRetryWorkflowRequest(for: item, choice: choice)
            // A note that already has a transcript compares the new one
            // before replacing it (#457); a first transcript is just saved.
            request.deliversCandidate = comparesFirst && Self.hasTranscriptText(item)
            // Before starting: the start publishes the new attempt's 0% bar.
            cloudTranscriptionProgressByHistoryID.removeValue(forKey: item.id)
            if transcriptionRetryWorkflow.startManual(
                request: request,
                runtime: transcriptionRetryWorkflowRuntime()
            ) {
                clearUnchangedRetranscription(noteID: item.id)
            }
        } catch {
            let issue = userIssue(
                for: error,
                fallbackCode: .audioUnreadable
            )
            errorMessage = issue.record.presentation().compactMessage
        }
    }

    @MainActor
    private func copyRetryTranscriptToPasteboardIfNeeded(_ transcript: String) {
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTranscript.isEmpty else { return }
        lastTranscript = trimmedTranscript
        writeDictationStringToPasteboard(trimmedTranscript)
    }

    /// The context, intent, vocabulary, and prompt a retry restores from a
    /// note. Audio-only notes never captured context, so they use current
    /// settings instead.
    @MainActor
    private func restoredRetryInputs(for item: PipelineHistoryItem) -> (
        context: AppContext,
        intent: SessionIntent,
        customVocabulary: String,
        customSystemPrompt: String
    ) {
        let isAudioOnly = item.machineStatus == .audioOnly
        let usesStoredContext = !isAudioOnly && !disableContextCapture
        let storedContextIsUsable = usesStoredContext
            && !Self.isPlaceholderContextSummary(item.contextSummary)
        let restoredContext = AppContext(
            appName: isAudioOnly ? nil : item.contextAppName,
            bundleIdentifier: isAudioOnly ? nil : item.contextBundleIdentifier,
            windowTitle: isAudioOnly ? nil : item.contextWindowTitle,
            selectedText: isAudioOnly ? nil : item.capturedSelection,
            currentActivity: storedContextIsUsable ? item.contextSummary : "",
            contextSystemPrompt: isAudioOnly ? nil : item.contextSystemPrompt,
            contextPrompt: isAudioOnly ? nil : item.contextPrompt,
            screenshotDataURL: isAudioOnly ? nil : item.contextScreenshotDataURL,
            screenshotMimeType: !isAudioOnly
                && item.contextScreenshotDataURL != nil
                ? "image/jpeg"
                : nil,
            screenshotError: nil,
            userIssueRecord: usesStoredContext && !storedContextIsUsable
                ? QuillUserIssueRecord(code: .contextUnavailable)
                : nil
        )
        let restoredIntent = SessionIntent.fromPersisted(
            intent: item.intent,
            selectedText: item.selectedText
        )
        let retryCustomVocabulary = isAudioOnly
            ? customVocabulary
            : item.customVocabulary
        let retryCustomSystemPrompt = isAudioOnly
            ? customSystemPrompt
            : item.customSystemPrompt
        return (restoredContext, restoredIntent, retryCustomVocabulary, retryCustomSystemPrompt)
    }

    /// Why Retry Post-processing can't run for a note right now, so the note
    /// can say so instead of the button doing nothing.
    enum PostProcessingRetryBlocker: Equatable {
        case postProcessingOff
        case noTranscript
        /// Cleanup runs on the original, so it would replace the edit.
        case transcriptEdited
    }

    func postProcessingRetryBlocker(
        for item: PipelineHistoryItem
    ) -> PostProcessingRetryBlocker? {
        if disablePostProcessing { return .postProcessingOff }
        if item.rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .noTranscript
        }
        if pipelineHistoryStore.fieldClock(id: item.id)?.transcriptWasEditedByHand == true {
            return .transcriptEdited
        }
        return nil
    }

    /// Runs post-processing again on a note's stored raw transcript, without
    /// transcribing the audio again. Used when only cleanup failed.
    @MainActor
    func retryPostProcessing(item: PipelineHistoryItem) {
        guard requireAvailableHistoryForMutation(),
              postProcessingRetryBlocker(for: item) == nil,
              !retryingItemIDs.contains(item.id) else { return }
        let storedRawTranscript = item.rawTranscript
        let storedEditedTranscript = item.postProcessedTranscript
        let rawTranscript = storedRawTranscript
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let restored = restoredRetryInputs(for: item)
        let completion = TranscriptionCompletionSnapshot(
            postProcessingEnabled: true,
            outputLanguage: outputLanguage,
            pressEnterCommandEnabled: isPressEnterVoiceCommandEnabled
        )
        let service = makePostProcessingService()
        let macros = voiceMacros
        let noteID = item.id
        let spokenLanguage = item.spokenLanguage ?? SpokenLanguageResolver.resolve(
            requestedLanguageCode: item.transcriptionLanguageCode,
            engineLanguageCode: nil,
            transcript: rawTranscript
        )
        retryingItemIDs.insert(noteID)
        let stopSwitch = beginPostProcessing(noteID: noteID, intent: restored.intent)

        Task { @MainActor [weak self] in
            let processing = await Self.processRetryTranscription(
                TranscriptionResult(text: rawTranscript, spokenLanguage: spokenLanguage),
                intent: restored.intent,
                context: restored.context,
                postProcessingService: service,
                voiceMacros: macros,
                customVocabulary: restored.customVocabulary,
                customSystemPrompt: restored.customSystemPrompt,
                completion: completion,
                trimsFinalTranscript: true,
                stopSwitch: stopSwitch
            )
            guard let self else { return }
            defer {
                self.retryingItemIDs.remove(noteID)
                self.endPostProcessing(noteID: noteID, stopSwitch: stopSwitch)
            }
            // The transcript changed meanwhile (edited, cleared, or
            // transcribed again): this result would replace newer text.
            // Stopped (#699): the note keeps its cleanup warning, and with
            // it Retry Post-processing.
            guard !processing.postProcessingStopped,
                  let current = self.pipelineHistory.first(where: { $0.id == noteID }),
                  current.rawTranscript == storedRawTranscript,
                  current.postProcessedTranscript == storedEditedTranscript else { return }
            // The note is already partly cleaned, and this cleanup failed or
            // didn't run, so it has only the original text: keep the note and
            // its warning.
            // The same for one that left as many parts original, or more.
            if let kept = current.userIssueRecord, kept.keepsPartOfOriginal {
                if processing.prompt?.isEmpty != false { return }
                if let new = NoteMachineStatus.userIssueRecord(
                    postProcessingStatus: processing.postProcessingStatus
                ), new.keepsPartOfOriginal,
                    (new.context.originalChunkCount ?? 0) >= (kept.context.originalChunkCount ?? 0) { return }
            }
            // Keep the note's raw transcript and audio; replace only the
            // cleaned text and its outcome.
            let replacement = PipelineHistoryTranscriptionReplacement(
                rawTranscript: current.rawTranscript,
                postProcessedTranscript: processing.finalTranscript,
                postProcessingPrompt: processing.prompt,
                postProcessingStatus: processing.postProcessingStatus,
                aiProcessingOutcome: processing.aiProcessingOutcome.pipelineHistoryStatus,
                debugStatus: current.debugStatus,
                customVocabulary: restored.customVocabulary,
                customSystemPrompt: restored.customSystemPrompt,
                usedLocalTranscription: current.usedLocalTranscription,
                usedPostProcessing: true,
                transcriptionLanguageCode: current.transcriptionLanguageCode,
                spokenLanguage: processing.spokenLanguage,
                localTranscriptionModelID: current.localTranscriptionModelID,
                transcriptFileName: current.transcriptFileName
            )
            let updated = current.replacingTranscription(with: replacement)
            // Keep the transcript file in step, as editing does, so a
            // fallback load after a restart shows the cleaned text too.
            if let fileName = current.transcriptFileName {
                let fileURL = self.storageLayout.transcriptDirectory
                    .appendingPathComponent(fileName)
                try? processing.finalTranscript.write(
                    to: fileURL,
                    atomically: true,
                    encoding: .utf8
                )
            }
            do {
                try self.pipelineHistoryStore.update(updated)
                self.updatePipelineHistoryItem(updated)
            } catch {
                self.errorMessage = QuillUserIssueRecord(code: .historyPersistenceUnavailable)
                    .presentation().compactMessage
            }
        }
    }

    /// The model a saved job was picked to run for this note (#784), when it
    /// can run now; nil for a job on the selected model, an older job, or
    /// a picked model that isn't ready.
    @MainActor
    func savedJobPickedChoice(for item: PipelineHistoryItem) -> TranscriptionBackendChoice? {
        guard let record = try? cloudTranscriptionJobStore.load(historyID: item.id),
              let modelID = record.resumeModel.pickedModelID else { return nil }
        let choice: TranscriptionBackendChoice
        switch record.identity.backend {
        case .cloud:
            choice = .apiStandard(modelID: modelID)
        case .localAI:
            choice = .localAI(modelID: modelID)
        }
        guard noteBrowserRetryOptions(for: item)?.isChoiceReady(choice) == true else {
            return nil
        }
        return choice
    }

    @MainActor
    private func transcriptionRetryWorkflowRequest(
        for item: PipelineHistoryItem,
        choice: TranscriptionBackendChoice? = nil
    ) throws -> TranscriptionRetryWorkflowRequest {
        guard let audioFileName = item.audioFileName,
              let audioURL = noteBrowserStoredAudioURL(for: item) else {
            throw TranscriptionError.submissionFailed(
                "Audio file not found for retry."
            )
        }

        let options = retryOptions(for: audioURL)
        guard let retryChoice = Self.resolvedRetryChoice(
            picked: choice,
            stored: options.explicitRetryChoice,
            transcriptionEnabled: transcriptionEnabled,
            supportedChoices: options.supportedChoices
        ) else {
            let reason = options.displayRows.first(where: {
                $0.choice == currentNoteBrowserTranscriptionChoice
            })?.unavailableReason
                ?? "Selected transcription method is unavailable."
            throw TranscriptionError.submissionFailed(reason)
        }
        let configuration = audioImportConfiguration(for: retryChoice)
        let restored = restoredRetryInputs(for: item)
        let restoredContext = restored.context
        let restoredIntent = restored.intent
        let retryCustomVocabulary = restored.customVocabulary
        let retryCustomSystemPrompt = restored.customSystemPrompt
        let storedTranscriptionLanguage = TranscriptionLanguage.find(
            code: item.transcriptionLanguageCode
        )
        let completion = TranscriptionCompletionSnapshot(
            postProcessingEnabled: !disablePostProcessing,
            outputLanguage: outputLanguage,
            pressEnterCommandEnabled: isPressEnterVoiceCommandEnabled
        )


        let execution: TranscriptionExecutionSnapshot
        let failureContext: TranscriptionRetryFailureContext
        let retryLocalAIExecution = localAITranscriptionExecutionSnapshot(
            for: retryChoice
        )
        if configuration.useLocalTranscription {
            execution = .local(
                LocalTranscriptionExecutionSnapshot(
                    model: configuration.localTranscriptionModel,
                    localWhisperPath: localWhisperPath.isEmpty
                        ? nil
                        : localWhisperPath,
                    useLegacyMlxWhisper: configuration.useLegacyMlxWhisper,
                    language: storedTranscriptionLanguage,
                    nativeWhisperExecution: nativeWhisperExecutionSnapshot(
                        for: retryChoice
                    ),
                    localAIExecution: retryLocalAIExecution
                ),
                completion
            )
            failureContext = TranscriptionRetryFailureContext(
                fallbackCode: .localTranscriptionFailed,
                providerHost: nil,
                modelID: retryLocalAIExecution?.modelID
                    ?? configuration.localTranscriptionModel.id,
                localBackend: retryLocalAIExecution != nil
                    ? LocalAITranscriptionExecutionSnapshot.backendLabel
                    : configuration.useLegacyMlxWhisper
                        ? "Legacy MLX Whisper"
                        : "Native Whisper"
            )
        } else {
            let cloud = try CloudTranscriptionExecutionSnapshot(
                baseURL: resolvedTranscriptionBaseURL,
                apiKey: resolvedTranscriptionAPIKey,
                model: configuration.transcriptionModel,
                language: storedTranscriptionLanguage.whisperArgument,
                encodedUploadCeilingBytes: 20_000_000
            )
            execution = .cloud(cloud, completion)
            failureContext = TranscriptionRetryFailureContext(
                fallbackCode: .providerConfigurationInvalid,
                providerHost: cloud.baseURL.host,
                modelID: cloud.model,
                localBackend: nil
            )
        }

        let capturedService = makePostProcessingService()
        let capturedMacros = voiceMacros
        let capturedIntent = restoredIntent
        let capturedContext = restoredContext
        let capturedVocabulary = retryCustomVocabulary
        let capturedSystemPrompt = retryCustomSystemPrompt
        let capturedCompletion = completion
        let retryNoteID = item.id
        let processing = TranscriptionRetryProcessingBehavior { [weak self] transcription in
            // Mark the note as post-processing while the retry cleans up the
            // transcript, so the Note Browser says "Post-processing…".
            let marksPostProcessing = capturedCompletion.postProcessingEnabled
            let stopSwitch = marksPostProcessing
                ? self?.beginPostProcessing(noteID: retryNoteID, intent: capturedIntent)
                : nil
            defer {
                if marksPostProcessing {
                    self?.endPostProcessing(noteID: retryNoteID, stopSwitch: stopSwitch)
                }
            }
            return await Self.processRetryTranscription(
                transcription,
                intent: capturedIntent,
                context: capturedContext,
                postProcessingService: capturedService,
                voiceMacros: capturedMacros,
                customVocabulary: capturedVocabulary,
                customSystemPrompt: capturedSystemPrompt,
                completion: capturedCompletion,
                trimsFinalTranscript: true,
                stopSwitch: stopSwitch
            )
        }

        return TranscriptionRetryWorkflowRequest(
            origin: .manual,
            deliveryPolicy: .interactive,
            initialItem: item,
            sourceIdentity: TranscriptionRetrySourceIdentity(
                noteID: item.id,
                noteTimestamp: item.timestamp,
                audioFileName: audioFileName
            ),
            audioURL: audioURL,
            execution: execution,
            cloudDependencies: dependencies
                .makeRetryCloudTranscriptionDependencies(),
            processing: processing,
            historyMetadata: TranscriptionRetryHistoryMetadata(
                customVocabulary: retryCustomVocabulary,
                customSystemPrompt: retryCustomSystemPrompt,
                usedLocalTranscription: configuration.useLocalTranscription,
                usedPostProcessing: completion.postProcessingEnabled,
                transcriptionLanguageCode: storedTranscriptionLanguage.code,
                localTranscriptionModelID: retryLocalAIExecution?.modelID
                    ?? configuration.localTranscriptionModel.id,
                successDebugStatus: "Retried"
            ),
            failureContext: failureContext,
            pickedModelID: Self.retryPickedModelID(
                choice: choice,
                selected: currentNoteBrowserTranscriptionChoice,
                execution: execution
            )
        )
    }

    /// The model a one-time retry saves with its job (#784): the model
    /// picked for this note, so a resume after a relaunch uses it instead of
    /// the selected one. Nil for a retry with the selected model (picked or
    /// not) and for models that keep no job (Native Whisper, legacy MLX).
    static func retryPickedModelID(
        choice: TranscriptionBackendChoice?,
        selected: TranscriptionBackendChoice,
        execution: TranscriptionExecutionSnapshot
    ) -> String? {
        guard let choice, choice != selected else { return nil }
        switch execution {
        case .cloud(let cloud, _):
            return cloud.model
        case .local(let local, _):
            return local.localAIExecution?.modelID
        }
    }

    /// The same for an import (#784): a model picked in the import sheet
    /// that isn't the selected one is saved with the job, so an import cut
    /// off by a relaunch resumes on it. Nil for the selected model, for the
    /// saved Cloud model (a resume already runs it, and it keeps following
    /// Settings, for example while Realtime is selected), and for models
    /// that keep no job.
    static func importPickedModelID(
        choice: TranscriptionBackendChoice,
        selected: TranscriptionBackendChoice,
        savedCloudModelID: String
    ) -> String? {
        guard choice != selected else { return nil }
        switch choice {
        case .apiStandard(let modelID):
            return modelID == savedCloudModelID ? nil : modelID
        case .localAI(let modelID):
            return modelID
        case .apiRealtime, .nativeWhisper, .legacyMlxWhisper, .appleLive:
            return nil
        }
    }

    @MainActor
    private func transcriptionRetryWorkflowRuntime()
        -> TranscriptionRetryWorkflowRuntime
    {
        let historyStore = pipelineHistoryStore
        let assetStore = noteAssetStore
        let jobStore = cloudTranscriptionJobStore
        let coordinator = cloudTranscriptionHistoryCoordinator
        return TranscriptionRetryWorkflowRuntime(
            history: TranscriptionRetryHistoryAccess(
                durability: { historyStore.durability },
                item: { id in
                    let history = historyStore.loadAllHistory()
                    guard historyStore.availability == .ready else {
                        throw PipelineHistoryStoreError.storeUnavailable
                    }
                    return history.first(where: { $0.id == id })
                },
                persist: { item, requiresDurableStore in
                    try historyStore.update(
                        item,
                        requiresDurableStore: requiresDurableStore
                    )
                }
            ),
            assets: TranscriptionRetryAssetAccess(
                saveTranscript: { rawTranscript, postProcessedTranscript in
                    try assetStore.saveTranscript(
                        rawTranscript: rawTranscript,
                        postProcessedTranscript: postProcessedTranscript
                    )
                },
                deleteTranscript: { fileName in
                    try assetStore.deleteTranscript(fileName: fileName)
                }
            ),
            cloud: TranscriptionRetryCloudAccess(
                jobStore: jobStore,
                cancelExistingExecution: { historyID in
                    coordinator.cancelAndInvalidate(
                        historyID: historyID,
                        store: jobStore
                    )
                }
            )
        )
    }

    @MainActor
    private static func processRetryTranscription(
        _ transcription: TranscriptionResult,
        intent: SessionIntent,
        context: AppContext,
        postProcessingService: PostProcessingService,
        voiceMacros: [VoiceMacro],
        customVocabulary: String,
        customSystemPrompt: String,
        completion: TranscriptionCompletionSnapshot,
        trimsFinalTranscript: Bool,
        stopSwitch: PostProcessingStopSwitch? = nil
    ) async -> TranscriptionRetryProcessingResult {
        let parsedTranscript = parseTranscriptCommands(
            from: transcription.text,
            pressEnterCommandEnabled: completion.pressEnterCommandEnabled
        )
        let macros = voiceMacros.map { macro in
            PrecomputedMacro(
                original: macro,
                normalizedCommand: normalize(macro.command)
            )
        }
        let result = await processTranscript(
            parsedTranscript.transcript,
            intent: intent,
            context: context,
            postProcessingService: postProcessingService,
            precomputedMacros: macros,
            customVocabulary: customVocabulary,
            customSystemPrompt: customSystemPrompt,
            outputLanguage: completion.outputLanguage,
            spokenLanguage: transcription.spokenLanguage,
            postProcessingEnabled: completion.postProcessingEnabled,
            stopSwitch: stopSwitch
        )
        let disposition: TranscriptionRetryProcessingDisposition
        switch result.outcome {
        case .postProcessingRawFallback,
             .postProcessingFailedFallback,
             .commandModeFailedFallback:
            disposition = .fallback
        default:
            disposition = .succeeded
        }
        let status = result.userIssueRecord?.persistedStatus
            ?? context.userIssueRecord?.persistedStatus
            ?? statusMessage(
                for: result.outcome,
                parsedTranscript: parsedTranscript,
                isRetry: true
            )
        return TranscriptionRetryProcessingResult(
            rawTranscript: parsedTranscript.transcript,
            finalTranscript: trimsFinalTranscript
                ? result.finalTranscript.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                : result.finalTranscript,
            prompt: result.prompt,
            postProcessingStatus: status,
            aiProcessingOutcome: result.aiProcessingOutcome,
            spokenLanguage: transcription.spokenLanguage,
            disposition: disposition,
            postProcessingStopped: Self.wasPostProcessingStopped(result.outcome)
        )
    }

    /// The person stopped the cleanup (#699): the note then records no
    /// post-processing.
    private static func wasPostProcessingStopped(
        _ outcome: TranscriptProcessingOutcome
    ) -> Bool {
        guard case .postProcessingStopped = outcome else { return false }
        return true
    }

    func updatePermissionStatus(accessibility: Bool, screenRecording: Bool) {
        if hasAccessibility != accessibility {
            hasAccessibility = accessibility
        }
        if hasScreenRecordingPermission != screenRecording {
            hasScreenRecordingPermission = screenRecording
        }
    }

    @MainActor
    func startAccessibilityPolling() {
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        updatePermissionStatus(
            accessibility: AXIsProcessTrusted(),
            screenRecording: hasScreenCapturePermission()
        )
        if hasAccessibility && hasScreenRecordingPermission {
            return
        }
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updatePermissionStatus(
                    accessibility: AXIsProcessTrusted(),
                    screenRecording: self.hasScreenCapturePermission()
                )
                if self.hasAccessibility && self.hasScreenRecordingPermission {
                    self.stopAccessibilityPolling()
                }
            }
        }
    }

    @MainActor
    func stopAccessibilityPolling() {
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
    }

    /// Opens Accessibility settings with the drag-to-add guide. The system
    /// "control this computer" dialog is not shown at the same time (#370).
    @MainActor
    func openAccessibilitySettings() {
        guidePermission(.accessibility)
    }

    /// Shows the native macOS Accessibility prompt directly (the system "wants to
    /// control this computer" dialog) without our own explanatory alert and
    /// without force-opening System Settings — the system dialog already has an
    /// "Open System Settings" button. Used at launch so the user sees a single
    /// native prompt. macOS only surfaces this dialog while the app is still
    /// undetermined; once the user has decided it no-ops, and the menu-bar
    /// "Accessibility Required" warning remains the path back.
    func promptForAccessibilityAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    func openProviderSettings() {
        selectedSettingsTab = .models
        NotificationCenter.default.post(name: .showSettings, object: nil)
    }

    func openCalendarSettings() {
        selectedSettingsTab = .calendar
        NotificationCenter.default.post(name: .showSettings, object: nil)
    }

    #if QUILL_DESIGN_SHOTS
    /// Design screenshots only (`DesignSceneFixture`): reads the notes and
    /// their stored notices again, and shows a synthetic retranscription
    /// waiting to be compared, without running a retry. It is a picture:
    /// Keep and Use do nothing, since no retry is waiting behind it.
    @MainActor
    func applyDesignScene(transcriptionCandidate: String?, summaryCandidate: MeetingSummaryEnvelope?, noteID: UUID?) {
        guard DesignSceneFixture.active != nil else { return }
        applyLoadedHistory(pipelineHistoryStore.loadAllHistory())
        if let transcriptionCandidate, let noteID {
            transcriptionCandidates[noteID] = transcriptionCandidate
        }
        if let summaryCandidate, let noteID {
            meetingSummaryCandidates[noteID] = MeetingSummaryCandidate(
                envelope: summaryCandidate,
                attempt: MeetingSummaryAttempt(
                    occurredAt: summaryCandidate.generatedAt, outcome: .succeeded, backendKind: summaryCandidate.backendKind,
                    modelID: summaryCandidate.modelID, providerHost: nil, language: nil, issue: nil
                )
            )
        }
    }
    #endif

    /// Opens the Note Browser on a note.
    @MainActor
    func openNoteInBrowser(id: UUID) {
        noteBrowserOpenRequest = id
        NotificationCenter.default.post(name: .showNoteBrowser, object: nil)
    }

    func openMicrophoneSettings() {
        openPrivacySettingsPane("Privacy_Microphone")
    }

    func openSpeechRecognitionSettings() {
        openPrivacySettingsPane("Privacy_SpeechRecognition")
    }

    func requestMicrophoneAccess(completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            refreshAvailableMicrophones()
            DispatchQueue.main.async {
                completion(true)
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.refreshAvailableMicrophones()
                    }
                    completion(granted)
                }
            }
        case .denied, .restricted:
            openMicrophoneSettings()
            DispatchQueue.main.async {
                completion(false)
            }
        @unknown default:
            openMicrophoneSettings()
            DispatchQueue.main.async {
                completion(false)
            }
        }
    }


    func hasScreenCapturePermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Recording with system audio needs Screen & System Audio Recording.
    /// When it is missing, open Settings with the guide instead of the system
    /// dialog, so one recording start never shows two permission windows (#370).
    @MainActor
    func requestScreenCapturePermissionForRecordingStart() async -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        guidePermission(.screenRecording)
        return false
    }

    /// Opens Screen & System Audio Recording settings with the drag-to-add
    /// guide. The system permission dialog is not shown at the same time (#370).
    @MainActor
    func requestScreenCapturePermission() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        guidePermission(.screenRecording)
    }

    /// Called after a capture actually failed. The preflight can still report
    /// access until relaunch when it was revoked mid-session, so the pane
    /// opens either way.
    @MainActor
    func openScreenCaptureSettings() {
        guidePermission(.screenRecording, opensPaneWhenGranted: true)
    }

    @MainActor
    var isPermissionGuidePresented: Bool {
        permissionGuide.isPresented
    }

    /// Shows System Settings plus the guide panel for a permission that is
    /// granted by adding Quill to a Settings list.
    @MainActor
    func guidePermission(
        _ kind: PermissionGuideKind,
        opensPaneWhenGranted: Bool = false
    ) {
        let isGranted: @MainActor () -> Bool = switch kind {
        case .screenRecording: { CGPreflightScreenCaptureAccess() }
        case .accessibility: { AXIsProcessTrusted() }
        case .calendars: { AppleCalendarService.authorization() == .granted }
        }
        guard !isGranted() else {
            if kind == .calendars {
                refreshAppleCalendarAuthorization()
            } else {
                refreshPermissionStatus()
            }
            if opensPaneWhenGranted {
                NSWorkspace.shared.open(kind.settingsURL)
            }
            return
        }
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Quill"
        permissionGuide.present(
            kind: kind,
            appName: appName,
            appURL: Bundle.main.bundleURL,
            isGranted: isGranted,
            onGranted: { [weak self] in
                guard let self else { return }
                guard kind == .calendars else {
                    self.refreshPermissionStatus()
                    return
                }
                self.refreshAppleCalendarAuthorization()
                if self.appleCalendarSelectedIDs.isEmpty {
                    self.calendarSelectionSheetProvider = .apple
                }
            }
        )
    }

    @MainActor
    private func refreshPermissionStatus() {
        updatePermissionStatus(
            accessibility: AXIsProcessTrusted(),
            screenRecording: CGPreflightScreenCaptureAccess()
        )
    }

    private func openPrivacySettingsPane(_ pane: String) {
        let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
        if let url = settingsURL {
            NSWorkspace.shared.open(url)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Revert the toggle on failure without re-triggering didSet
            let current = SMAppService.mainApp.status == .enabled
            if current != launchAtLogin {
                launchAtLogin = current
            }
        }
    }

    func refreshLaunchAtLoginStatus() {
        let current = SMAppService.mainApp.status == .enabled
        if current != launchAtLogin {
            launchAtLogin = current
        }
    }

    func refreshAvailableMicrophones() {
        guard !isRecording, !audioRecorder.isRecording else {
            needsMicrophoneRefreshAfterRecording = true
            return
        }

        needsMicrophoneRefreshAfterRecording = false
        let microphoneSnapshot = AudioDevice.inputDeviceSnapshot()
        availableMicrophones = microphoneSnapshot.devices
        systemDefaultMicrophoneName = microphoneSnapshot.defaultInputDeviceName
    }

    private func refreshAvailableMicrophonesIfNeeded() {
        guard needsMicrophoneRefreshAfterRecording else { return }
        refreshAvailableMicrophones()
    }

    private func installAudioDeviceObservers() {
        removeAudioDeviceObservers()

        let notificationCenter = NotificationCenter.default
        let refreshOnAudioDeviceChange: (Notification) -> Void = { [weak self] notification in
            guard let device = notification.object as? AVCaptureDevice,
                  device.hasMediaType(.audio) else {
                return
            }
            self?.refreshAvailableMicrophones()
        }

        audioDeviceObservers.append(
            notificationCenter.addObserver(
                forName: .AVCaptureDeviceWasConnected,
                object: nil,
                queue: .main,
                using: refreshOnAudioDeviceChange
            )
        )
        audioDeviceObservers.append(
            notificationCenter.addObserver(
                forName: .AVCaptureDeviceWasDisconnected,
                object: nil,
                queue: .main,
                using: refreshOnAudioDeviceChange
            )
        )

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refreshAvailableMicrophones()
            }
        }
        guard AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            listener
        ) == noErr else {
            return
        }
        defaultInputDeviceListener = listener
        defaultInputDeviceListenerAddress = address
    }

    var usesFnShortcut: Bool {
        holdShortcut.usesFnKey || toggleShortcut.usesFnKey || copyAgainShortcut.usesFnKey
    }

    var hasEnabledHoldShortcut: Bool {
        !holdShortcut.isDisabled
    }

    var hasEnabledToggleShortcut: Bool {
        !toggleShortcut.isDisabled
    }

    var shortcutStatusText: String {
        if hotkeyMonitoringErrorMessage != nil {
            return localizedCatalogString("Global shortcuts unavailable")
        }

        switch (hasEnabledHoldShortcut, hasEnabledToggleShortcut) {
        case (true, true):
            return String(format: localizedCatalogString("Hold %@ or tap %@ to dictate"), holdShortcut.displayName, toggleShortcut.displayName)
        case (true, false):
            return LocalizedUserMessage.shortcutStatus(shortcut: holdShortcut.displayName, isToggleMode: false)
        case (false, true):
            return LocalizedUserMessage.shortcutStatus(shortcut: toggleShortcut.displayName, isToggleMode: true)
        case (false, false):
            return localizedCatalogString("No dictation shortcut enabled")
        }
    }

    var shortcutStartDelayMilliseconds: Int {
        Int((shortcutStartDelay * 1000).rounded())
    }

    /// Only a real custom binding: a preset kept here by an older build
    /// already has its own picker row (#517).
    func savedCustomShortcut(for role: ShortcutRole) -> ShortcutBinding? {
        let binding: ShortcutBinding?
        switch role {
        case .hold:
            binding = savedHoldCustomShortcut
        case .toggle:
            binding = savedToggleCustomShortcut
        case .recordingCancel:
            binding = savedRecordingCancelCustomShortcut
        case .copyAgain:
            binding = savedCopyAgainCustomShortcut
        }
        return binding?.isCustom == true ? binding : nil
    }

    var savedRecordingCancelShortcut: ShortcutBinding? {
        savedRecordingCancelCustomShortcut
    }

    var commandModeManualModifierValidationMessage: String? {
        guard isCommandModeEnabled, commandModeStyle == .manual else { return nil }
        return commandModeManualModifierCollisionMessage(for: commandModeManualModifier)
            ?? recordingCancelShortcutCollisionMessage()
    }

    @discardableResult
    func setCommandModeEnabled(_ enabled: Bool) -> String? {
        isCommandModeEnabled = enabled
        if enabled, commandModeStyle == .manual {
            return commandModeManualModifierCollisionMessage(for: commandModeManualModifier)
                ?? recordingCancelShortcutCollisionMessage()
        }
        return nil
    }

    @discardableResult
    func setCommandModeStyle(_ style: CommandModeStyle) -> String? {
        commandModeStyle = style
        if isCommandModeEnabled, style == .manual {
            return commandModeManualModifierCollisionMessage(for: commandModeManualModifier)
                ?? recordingCancelShortcutCollisionMessage()
        }
        return nil
    }

    @discardableResult
    func setCommandModeManualModifier(_ modifier: CommandModeManualModifier) -> String? {
        // Match sibling setters: always commit, then validate.
        commandModeManualModifier = modifier
        if isCommandModeEnabled, commandModeStyle == .manual {
            return commandModeManualModifierCollisionMessage(for: modifier)
                ?? recordingCancelShortcutCollisionMessage(
                    permittedAdditionalExactMatchModifiers: modifier.shortcutModifier
                )
        }
        return nil
    }

    @discardableResult
    func setRecordingCancelShortcut(_ binding: ShortcutBinding) -> String? {
        let binding = binding.normalizedForStorageMigration()
        guard !cancelShortcutOverlapsDictationShortcut(binding, holdShortcut),
              !cancelShortcutOverlapsDictationShortcut(binding, toggleShortcut) else {
            return "Cancel shortcut must be distinct from dictation shortcuts."
        }
        guard !binding.conflicts(with: copyAgainShortcut) else {
            return "Cancel shortcut must be distinct from Paste Again."
        }

        if binding.isCustom && binding != .defaultRecordingCancel {
            savedRecordingCancelCustomShortcut = binding
        }
        recordingCancelShortcut = binding
        return nil
    }

    @discardableResult
    func setShortcut(_ binding: ShortcutBinding, for role: ShortcutRole) -> String? {
        let binding = binding.normalizedForStorageMigration()
        if role == .recordingCancel {
            return setRecordingCancelShortcut(binding)
        }

        if role == .hold || role == .toggle {
            let otherDictationBinding = role == .hold ? toggleShortcut : holdShortcut
            guard !binding.conflicts(with: otherDictationBinding) else {
                return "Hold and tap shortcuts must be distinct."
            }
        }

        if role != .copyAgain, binding.conflicts(with: copyAgainShortcut) {
            return "This shortcut is already used by Paste Again."
        }
        if role == .copyAgain {
            if binding.conflicts(with: recordingCancelShortcut) {
                return "Paste Again cannot share a shortcut with Cancel Recording."
            }
            if binding.conflicts(with: holdShortcut) {
                return "Paste Again cannot share a shortcut with Hold to Talk."
            }
            if binding.conflicts(with: toggleShortcut) {
                return "Paste Again cannot share a shortcut with Tap to Toggle."
            }
            if isCommandModeEnabled, commandModeStyle == .manual,
               let message = commandModeManualModifierCollisionMessage(
                for: commandModeManualModifier,
                copyAgainBinding: binding
               ) {
                return message
            }
        }
        guard !cancelShortcutOverlapsDictationShortcut(recordingCancelShortcut, binding) else {
            return "Dictation shortcuts must be distinct from the cancel shortcut."
        }

        let nextHoldShortcut = role == .hold ? binding : holdShortcut
        let nextToggleShortcut = role == .toggle ? binding : toggleShortcut
        if isCommandModeEnabled,
           commandModeStyle == .manual,
           let message = commandModeManualModifierCollisionMessage(
            for: commandModeManualModifier,
            holdBinding: nextHoldShortcut,
            toggleBinding: nextToggleShortcut
           ) {
            return message
        }

        if role == .hold {
            if binding.isCustom {
                savedHoldCustomShortcut = binding
            }
            holdShortcut = binding
        } else if role == .toggle {
            if binding.isCustom {
                savedToggleCustomShortcut = binding
            }
            toggleShortcut = binding
        } else if role == .copyAgain {
            if binding.isCustom {
                savedCopyAgainCustomShortcut = binding
            }
            copyAgainShortcut = binding
        }

        return nil
    }

    private func recordingCancelShortcutCollisionMessage(
        permittedAdditionalExactMatchModifiers: ShortcutModifiers? = nil
    ) -> String? {
        let permittedAdditionalExactMatchModifiers = permittedAdditionalExactMatchModifiers
            ?? permittedAdditionalExactMatchModifiersForShortcutMatching
        if cancelShortcutOverlapsDictationShortcut(
            recordingCancelShortcut,
            holdShortcut,
            permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiers
        ) || cancelShortcutOverlapsDictationShortcut(
            recordingCancelShortcut,
            toggleShortcut,
            permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiers
        ) {
            return "Cancel shortcut must be distinct from dictation shortcuts."
        }
        return nil
    }

    private func cancelShortcutOverlapsDictationShortcut(
        _ cancel: ShortcutBinding,
        _ dictation: ShortcutBinding,
        permittedAdditionalExactMatchModifiers: ShortcutModifiers? = nil
    ) -> Bool {
        guard !cancel.isDisabled, !dictation.isDisabled else { return false }
        guard cancel.primaryInputOverlapsForCancellation(with: dictation) else { return false }

        let permittedAdditionalExactMatchModifiers = permittedAdditionalExactMatchModifiers
            ?? permittedAdditionalExactMatchModifiersForShortcutMatching
        let orderedModifierKeyCodes = Array(ShortcutBinding.modifierKeyCodes).sorted()
        let combinations = 1 << orderedModifierKeyCodes.count

        for mask in 0..<combinations {
            var pressedModifierKeyCodes: Set<UInt16> = []
            for (index, keyCode) in orderedModifierKeyCodes.enumerated() where (mask & (1 << index)) != 0 {
                pressedModifierKeyCodes.insert(keyCode)
            }

            if cancel.isActiveForCancellationConflict(
                pressedModifierKeyCodes: pressedModifierKeyCodes,
                permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiers
            ) && dictation.isActiveForCancellationConflict(
                pressedModifierKeyCodes: pressedModifierKeyCodes,
                permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiers
            ) {
                return true
            }
        }

        return false
    }

    private func commandModeManualModifierCollisionMessage(
        for modifier: CommandModeManualModifier,
        holdBinding: ShortcutBinding? = nil,
        toggleBinding: ShortcutBinding? = nil,
        copyAgainBinding: ShortcutBinding? = nil
    ) -> String? {
        let holdBinding = holdBinding ?? holdShortcut
        let toggleBinding = toggleBinding ?? toggleShortcut
        let copyAgainBinding = copyAgainBinding ?? copyAgainShortcut
        let manualModifier = modifier.shortcutModifier

        if !holdBinding.isDisabled && holdBinding.modifiers.contains(manualModifier) {
            return "That modifier is already part of the hold shortcut."
        }
        if !toggleBinding.isDisabled && toggleBinding.modifiers.contains(manualModifier) {
            return "That modifier is already part of the tap shortcut."
        }
        if !copyAgainBinding.isDisabled && copyAgainBinding.modifiers.contains(manualModifier) {
            return "That modifier is already part of the Paste Again shortcut."
        }
        // Modifier-only bindings carry identity in keyCode, not modifiers.
        if !holdBinding.isDisabled,
           holdBinding.kind == .modifierKey,
           let bindingModifier = ShortcutBinding.modifier(forKeyCode: holdBinding.keyCode),
           bindingModifier == manualModifier {
            return "That modifier is already the hold shortcut."
        }
        if !toggleBinding.isDisabled,
           toggleBinding.kind == .modifierKey,
           let bindingModifier = ShortcutBinding.modifier(forKeyCode: toggleBinding.keyCode),
           bindingModifier == manualModifier {
            return "That modifier is already the tap shortcut."
        }
        if !copyAgainBinding.isDisabled,
           copyAgainBinding.kind == .modifierKey,
           let bindingModifier = ShortcutBinding.modifier(forKeyCode: copyAgainBinding.keyCode),
           bindingModifier == manualModifier {
            return "That modifier is already the Paste Again shortcut."
        }

        return nil
    }

    /// Follows the setting, the microphone, and the recording. `isRecording`
    /// changes before the recorder starts, and the recorder's own flag clears
    /// only after its capture is torn down, so either one counts.
    private func startBluetoothMicWarmup() {
        allowsBluetoothMicWarmup.send(true)
        guard bluetoothMicWarmupCancellable == nil else { return }
        bluetoothMicWarmupCancellable = $keepBluetoothMicReady
            .combineLatest($selectedMicrophoneID, $selectedMicrophoneDeviceID, allowsBluetoothMicWarmup)
            .map { isOn, sourceID, deviceID, isAllowed -> String? in
                isOn && isAllowed && !AudioInputDevice.isSystemAudio(sourceID) ? deviceID : nil
            }
            .combineLatest($isRecording.combineLatest(audioRecorder.$isRecording) { $0 || $1 })
            .removeDuplicates { $0 == $1 }
            .sink { [bluetoothMicWarmup] selection, recording in
                bluetoothMicWarmup.update(selection: selection, recording: recording)
            }
        bluetoothMicWarmup.status
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$bluetoothMicStatus)
    }

    /// On quit. It takes a moment only while a headset is kept ready, and one
    /// that doesn't answer holds the quit up for three seconds at most.
    @MainActor
    private func releaseBluetoothMic() async {
        bluetoothMicWarmupCancellable = nil
        let (finished, signal) = AsyncStream<Void>.makeStream()
        bluetoothMicWarmup.suspend(quitting: true) { signal.finish() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { signal.finish() }
        for await _ in finished {}
    }

    func startHotkeyMonitoring() {
        shouldMonitorHotkeys = true
        startBluetoothMicWarmup()
        updateInsertionAccessibilityPreparation()
        hotkeyManager.onShortcutEvent = { [weak self] event in
            DispatchQueue.main.async {
                self?.handleShortcutEvent(event)
            }
        }
        hotkeyManager.onRecordingCancelShortcut = { [weak self] in
            guard let self else { return false }
            let shouldHandle = Thread.isMainThread
                ? self.shouldConfirmEscapeCancellation
                : DispatchQueue.main.sync {
                    self.shouldConfirmEscapeCancellation
                }
            guard shouldHandle else { return false }
            DispatchQueue.main.async {
                _ = self.handleEscapeKeyPress()
            }
            return true
        }
        hotkeyManager.onCopyAgainShortcut = { [weak self] in
            guard let self else { return false }
            if Thread.isMainThread {
                return MainActor.assumeIsolated {
                    self.copyLastTranscriptToPasteboard()
                }
            }
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    self.copyLastTranscriptToPasteboard()
                }
            }
        }
        restartHotkeyMonitoring()
    }

    /// On quit: browsers and editors go back to how Edit Mode found them. An
    /// app that doesn't answer holds the quit up for two seconds at most.
    @MainActor
    private func restoreAccessibilityOfOtherApps() async {
        pendingEditModeActivation?.cancel()
        insertionAccessibilityCancellable = nil
        let (finished, signal) = AsyncStream<Void>.makeStream()
        LazyAccessibilityActivation.restore(on: insertionAccessibilityQueue) { signal.finish() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { signal.finish() }
        for await _ in finished {}
    }

    func stopHotkeyMonitoring() {
        shouldMonitorHotkeys = false
        allowsBluetoothMicWarmup.send(false)
        pendingEditModeActivation?.cancel()
        insertionAccessibilityCancellable = nil
        hotkeyMonitoringErrorMessage = nil
        hotkeyManager.onShortcutEvent = nil
        hotkeyManager.onRecordingCancelShortcut = nil
        hotkeyManager.onCopyAgainShortcut = nil
        hotkeyManager.stop()
    }

    /// Whether a new dictation keeps its starting field: only while it would
    /// be pasted at all, so with Paste Automatically off no field is read.
    private var capturesInsertionTarget: Bool {
        originalFieldInsertionEnabled && !disableAutoPaste
    }

    private func updateInsertionAccessibilityPreparation() {
        pendingEditModeActivation?.cancel()
        insertionAccessibilityCancellable = nil
        guard shouldMonitorHotkeys, capturesInsertionTarget || isCommandModeEnabled else { return }
        insertionAccessibilityCancellable = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.prepareForegroundApplicationForInsertion()
                self?.prepareForegroundApplicationForEditMode()
            }
        prepareForegroundApplicationForInsertion()
        prepareForegroundApplicationForEditMode()
    }

    /// Chromium and Electron apps build their accessibility tree only once
    /// asked, so they are asked when they come to the front, only while Edit
    /// Mode is on. The shortcut's selection read then never waits for it.
    private func prepareForegroundApplicationForEditMode(matching snapshot: AppSelectionSnapshot? = nil) {
        let frontmost = NSWorkspace.shared.frontmostApplication
        // A late selection of an app that is no longer in front changes nothing.
        if let snapshot, snapshot.bundleIdentifier != frontmost?.bundleIdentifier { return }
        pendingEditModeActivation?.cancel()
        guard shouldMonitorHotkeys, isCommandModeEnabled, AXIsProcessTrusted(),
              let app = frontmost, app.processIdentifier > 0 else { return }
        let request = LazyAccessibilityRequest()
        pendingEditModeActivation = request
        LazyAccessibilityActivation.prepare(
            app: app,
            processIdentifier: app.processIdentifier,
            request: request,
            queue: insertionAccessibilityQueue
        )
    }

    /// A role query lets Electron apps expose their editor before the start
    /// snapshot, without reading any text.
    private func prepareForegroundApplicationForInsertion() {
        guard shouldMonitorHotkeys, capturesInsertionTarget, AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication else { return }
        let processIdentifier = app.processIdentifier
        insertionAccessibilityQueue.async {
            AppTextInsertionTarget.prepareAccessibility(processIdentifier: processIdentifier)
        }
    }

    func suspendHotkeyMonitoringForShortcutCapture() {
        isCapturingShortcut = true
        restartHotkeyMonitoring()
    }

    func resumeHotkeyMonitoringAfterShortcutCapture() {
        isCapturingShortcut = false
        restartHotkeyMonitoring()
    }

    private var permittedAdditionalExactMatchModifiersForShortcutMatching: ShortcutModifiers {
        if isCommandModeEnabled, commandModeStyle == .manual {
            return commandModeManualModifier.shortcutModifier
        }
        return []
    }

    private var activeShortcutConfiguration: ShortcutConfiguration {
        ShortcutConfiguration(
            hold: holdShortcut,
            toggle: toggleShortcut,
            recordingCancel: recordingCancelShortcut,
            copyAgain: copyAgainShortcut,
            permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiersForShortcutMatching
        )
    }

    private func restartHotkeyMonitoring() {
        guard shouldMonitorHotkeys, !isCapturingShortcut, !isAwaitingMicrophonePermission, !isAwaitingSpeechRecognitionPermission else {
            hotkeyManager.stop()
            return
        }

        do {
            try hotkeyManager.start(configuration: activeShortcutConfiguration)
            hotkeyMonitoringErrorMessage = nil
        } catch {
            hotkeyMonitoringErrorMessage = error.localizedDescription
            os_log(.error, log: recordingLog, "Hotkey monitoring failed to start: %{public}@", error.localizedDescription)
        }
    }

    @MainActor
    private func handleShortcutEvent(_ event: ShortcutEvent) {
        guard let action = shortcutSessionController.handle(
            event: event,
            isTranscribing: isTranscribing,
            doubleTapToToggleEnabled: doubleTapToToggleEnabled
        ) else {
            return
        }

        performShortcutAction(action)
    }

    @MainActor
    private func performShortcutAction(_ action: DictationShortcutAction) {
        doubleTapTimeoutWorkItem?.cancel()
        doubleTapTimeoutWorkItem = nil

        switch action {
        case .start(let mode):
            os_log(.info, log: recordingLog, "Shortcut start fired for mode %{public}@", mode.rawValue)
            scheduleShortcutStart(mode: mode)
        case .stop:
            cancelPendingShortcutStart()
            guard isRecording else {
                // A start still being prepared (from the menu bar, for
                // example) must not go on without a session to stop it.
                cancelPendingRecordingStart()
                shortcutSessionController.reset()
                activeRecordingTriggerMode = nil
                return
            }
            stopAndTranscribe()
        case .switchedToToggle:
            if isRecording {
                activeRecordingTriggerMode = .toggle
                overlayManager.setRecordingTriggerMode(.toggle, animated: true)
            } else if pendingShortcutStartMode != nil {
                pendingShortcutStartMode = .toggle
                if pendingShortcutStartTask == nil {
                    // A double tap paused this start; the second press confirms it.
                    pendingShortcutStartMode = nil
                    let origin = pendingShortcutStartOrigin ?? .toggle
                    if !startRecording(triggerMode: .toggle, opensNote: true, shortcut: origin) {
                        shortcutSessionController.reset()
                    }
                }
            }
        case .awaitDoubleTap(let window):
            // A tap shorter than the start delay must not record unless a
            // second press confirms it, so pause the start instead of racing it.
            pendingShortcutStartTask?.cancel()
            pendingShortcutStartTask = nil

            let workItem = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard let action = self.shortcutSessionController.handleDoubleTapTimeout() else {
                        // The session was reset meanwhile (Escape, a failed
                        // start): a start it paused doesn't linger.
                        if self.pendingShortcutStartTask == nil, self.pendingShortcutStartMode != nil {
                            self.cancelPendingShortcutStart()
                        }
                        return
                    }
                    self.performShortcutAction(action)
                }
            }
            doubleTapTimeoutWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + window, execute: workItem)
        }
    }

    @MainActor
    private func handleEscapeKeyPress() -> Bool {
        guard shouldConfirmEscapeCancellation else { return false }
        presentEscapeCancellationAlert()
        return true
    }

    @MainActor
    @discardableResult
    func copyLastTranscriptToPasteboard() -> Bool {
        guard !lastTranscript.isEmpty else { return false }
        let pendingClipboardRestore = writeTranscriptToPasteboard(lastTranscript)
        pasteAtCursorWhenShortcutReleased { [weak self] in
            self?.restoreClipboardIfNeeded(pendingClipboardRestore)
        }
        return true
    }

    @MainActor
    func registerSettingsDraftCommit(_ commit: @escaping () -> Void) -> UUID {
        let registrationID = UUID()
        settingsDraftCommits[registrationID] = commit
        return registrationID
    }

    @MainActor
    func unregisterSettingsDraftCommit(_ registrationID: UUID) {
        settingsDraftCommits[registrationID] = nil
    }

    @MainActor
    func commitSettingsDraftsBeforeRecordingStart() {
        let commits = Array(settingsDraftCommits.values)
        commits.forEach { $0() }
    }

    @MainActor
    func toggleRecording() {
        toggleRecording(opensNote: true, onStarted: nil)
    }

    /// The Note Browser's record button. Once the recording has started and
    /// has its note, `openNote` gets that note's ID, so the button opens only
    /// the recording it started (#541, #549).
    @MainActor
    func toggleRecordingFromNoteBrowser(openNote: @escaping @MainActor (UUID) -> Void) {
        toggleRecording(opensNote: false) { [weak self] in
            guard let noteID = self?.currentRecordingLiveNoteID else { return }
            openNote(noteID)
        }
    }

    /// `onStarted` runs only if this call starts a recording, once capture begins.
    @MainActor
    private func toggleRecording(opensNote: Bool, onStarted: (@MainActor () -> Void)?) {
        os_log(.info, log: recordingLog, "toggleRecording() called, isRecording=%{public}d", isRecording)
        cancelPendingShortcutStart()
        if isRecording {
            stopAndTranscribe()
        } else {
            if cancelPendingRecordingStart() {
                shortcutSessionController.reset()
                return
            }
            shortcutSessionController.beginManual(mode: .toggle)
            if !startRecording(triggerMode: .toggle, opensNote: opensNote, onStarted: onStarted) {
                shortcutSessionController.reset()
            }
        }
    }

    // MCP public interface
    @MainActor
    @discardableResult
    func startRecordingFromMCP() -> Bool {
        guard requireAvailableHistoryForMutation() else { return false }
        if transcriptionEnabled {
            lastTranscript = ""
        }
        mcpLastRecordingFailed = false
        shortcutSessionController.beginManual(mode: .toggle)
        guard startRecording(triggerMode: .toggle, opensNote: false) else {
            shortcutSessionController.reset()
            return false
        }
        return true
    }

    @MainActor
    func startRecordingFromCalendarReminder(_ action: CalendarRecordingReminderNotificationAction) {
        beginCalendarReminderRecording { [weak self] in
            self?.calendarRecordingReminderScheduler.markReminderHandledExternally(
                identifier: action.identifier,
                reminderGroupIdentifier: action.reminderGroupIdentifier
            )
        }
    }

    @MainActor
    func startRecordingFromCalendarReminder() {
        beginCalendarReminderRecording()
    }

    @MainActor
    private func beginCalendarReminderRecording(onStarted: (@MainActor () -> Void)? = nil) {
        guard !isRecording,
              recordingStartAdmissionLifecycle.isIdle,
              physicalAudioStartLifecycle.isIdle else {
            return
        }
        if transcriptionEnabled {
            lastTranscript = ""
        }
        shortcutSessionController.beginManual(mode: .toggle)
        if !startRecording(triggerMode: .toggle, opensNote: true, onStarted: onStarted) {
            activeRecordingCalendarSnapshot = nil
            shortcutSessionController.reset()
        }
    }

    @MainActor
    func stopRecordingFromMCP() -> MCPStopRecordingOutcome {
        guard isRecording else { return .notRecording }
        let shouldTranscribe = shouldTranscribeActiveRecording
        stopAndTranscribe()
        return shouldTranscribe ? .transcribing : .savingAudioOnly
    }

    @MainActor
    private func handleOverlayStopButtonPressed() {
        guard isRecording, activeRecordingTriggerMode == .toggle else { return }
        stopAndTranscribe()
    }

    @MainActor
    func requestTerminationWhileRecording() -> NSApplication.TerminateReply {
        if !pendingAudioOnlyStopIDs.isEmpty, !shouldConfirmTermination {
            shouldTerminateAfterTranscription = true
            return .terminateLater
        }
        guard shouldConfirmTermination else { return .terminateNow }
        guard !isEscapeCancelAlertPresented else { return .terminateCancel }

        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Quit while recording?")
        alert.informativeText = localizedCatalogString("Quill will stop the current recording, finish transcription, and quit when transcription is complete.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedCatalogString("Stop Recording and Quit"))
        alert.addButton(withTitle: localizedCatalogString("Cancel"))
        alert.icon = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)

        isEscapeCancelAlertPresented = true
        let response = alert.runModal()
        isEscapeCancelAlertPresented = false

        guard response == .alertFirstButtonReturn else { return .terminateCancel }
        shouldTerminateAfterTranscription = true

        if isRecording {
            stopAndTranscribe()
        } else {
            terminateIfReady()
        }

        return .terminateLater
    }

    @MainActor
    private var hasActiveModelDownload: Bool {
        isInstallingNativeWhisper || localAIWorkflow.hasActiveInstalls
    }

    @MainActor
    private func cancelNativeWhisperInstallIfNeeded() {
        guard isInstallingNativeWhisper else { return }
        cancelNativeWhisperInstall()
    }

    @MainActor
    private func cancelAllLocalAIInstalls() {
        pendingLocalAISelections.removeAll()
        for model in LocalAIModelCatalog.all {
            cancelLocalAIInstall(model)
        }
    }

    @MainActor
    func requestTerminationAfterModelCleanup(
        replyIsAlreadyPending: Bool = false
    ) -> NSApplication.TerminateReply {
        guard !isModelTerminationCleanupPending else { return .terminateLater }
        guard !isModelDownloadQuitAlertPresented else { return .terminateCancel }

        if hasActiveModelDownload {
            isModelDownloadQuitAlertPresented = true
            let response = Self.modelDownloadQuitAlertPresenter()
            isModelDownloadQuitAlertPresented = false
            guard response == .alertFirstButtonReturn else {
                if replyIsAlreadyPending {
                    Self.applicationTerminationReply(false)
                }
                return .terminateCancel
            }
        }

        cancelNativeWhisperInstallIfNeeded()
        cancelAllLocalAIInstalls()
        stopLocalAIIdleShutdownMonitoring()
        isModelTerminationCleanupPending = true
        nativeWhisperWorkflow.beginTerminationCleanup()
        localAIWorkflow.beginTerminationCleanup()
        let manager = localAIServerManager
        Task { [weak self] in
            guard let self else { return }
            await self.waitForNativeWhisperInstallToQuiesce()
            await self.waitForLocalAIInstallsToQuiesce()
            await manager.stop()
            await self.restoreAccessibilityOfOtherApps()
            await self.releaseBluetoothMic()
            await MainActor.run {
                Self.applicationTerminationReply(true)
            }
        }
        return .terminateLater
    }

    private var shouldConfirmEscapeCancellation: Bool {
        guard !isEscapeCancelAlertPresented else { return false }
        if isRecording || isTranscribing {
            return true
        }
        return pendingShortcutStartMode == .toggle || activeRecordingTriggerMode == .toggle
    }

    private var shouldConfirmTermination: Bool {
        isRecording || isTranscribing || pendingShortcutStartMode == .toggle || activeRecordingTriggerMode == .toggle
    }

    @MainActor
    private func terminateIfReady() {
        guard shouldTerminateAfterTranscription,
              !isRecording,
              !isTranscribing,
              pendingAudioOnlyStopIDs.isEmpty else { return }
        shouldTerminateAfterTranscription = false
        _ = requestTerminationAfterModelCleanup(replyIsAlreadyPending: true)
    }

    @MainActor
    private func presentEscapeCancellationAlert() {
        guard !isEscapeCancelAlertPresented else { return }
        isEscapeCancelAlertPresented = true

        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Cancel current recording?")
        alert.informativeText = localizedCatalogString("Press Cancel to keep recording, or Stop Recording to discard the current recording session.")
        alert.alertStyle = .warning
        alert.addButton(withTitle: localizedCatalogString("Stop Recording"))
        alert.addButton(withTitle: localizedCatalogString("Cancel"))
        alert.icon = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)

        let response = alert.runModal()
        isEscapeCancelAlertPresented = false

        guard response == .alertFirstButtonReturn else { return }

        if isTranscribing {
            cancelTranscription()
            return
        }

        if isRecording || pendingShortcutStartMode == .toggle || activeRecordingTriggerMode == .toggle {
            cancelToggleShortcutSession()
        }
    }

    @MainActor
    private func cancelToggleShortcutSession() {
        guard pendingShortcutStartMode == .toggle || activeRecordingTriggerMode == .toggle else { return }

        cancelPendingShortcutStart()
        _ = cancelPendingRecordingStart()
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        clearAudioRecorderCallbacks()
        liveTranscriber?.cancel()
        liveTranscriber = nil
        liveTranscriptionSession = nil
        if let id = currentRecordingLiveNoteID {
            currentRecordingLiveNoteID = nil
            pipelineHistory.removeAll { $0.id == id }
            if let deletedAssets = try? pipelineHistoryStore.delete(id: id) {
                cleanupDeletedPipelineHistoryAssets(deletedAssets)
            }
        }
        if let job = foregroundTranscriptionJob(), let id = job.liveNoteID {
            updateTranscriptionJob(job.id) { $0.liveNoteID = nil }
            pipelineHistory.removeAll { $0.id == id }
            if let deletedAssets = try? pipelineHistoryStore.delete(id: id) {
                cleanupDeletedPipelineHistoryAssets(deletedAssets)
            }
        }
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()
        cancelRecordingInitializationTimer()
        contextCaptureTask?.cancel()
        contextCaptureTask = nil
        capturedContext = nil
        activeRecordingStartedAt = nil
        activeRecordingCalendarSnapshot = nil
        activeRecordingTranscriptionEnabled = nil
        currentSessionIntent = .dictation
        isRecording = false
        errorMessage = nil
        debugStatusMessage = "Cancelled"
        let cancelledStatus = localizedCatalogString("Cancelled")
        statusText = cancelledStatus
        dismissTranscribingOverlay()
        tearDownRealtimeService()
        cancelActiveAudioRecorder()
        restoreAudioInterruptionIfNeeded()
        syncCriticalDictationActivity()
        refreshAvailableMicrophonesIfNeeded()
        if !isRecording && !isTranscribing && statusText == cancelledStatus {
            scheduleReadyStatusReset(after: 2, matching: [cancelledStatus])
        }
    }

    @MainActor
    private func cancelTranscription() {
        guard let job = foregroundTranscriptionJob() else { return }

        job.task?.cancel()
        transcribingIndicatorTask?.cancel()
        transcribingIndicatorTask = nil
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        currentSessionIntent = .dictation
        isRecording = false
        errorMessage = nil
        debugStatusMessage = "Cancelled"
        let cancelledStatus = localizedCatalogString("Cancelled")
        statusText = cancelledStatus
        dismissTranscribingOverlay()
        cleanupActiveAudioRecordersIfIdle()
        if let audioFileName = job.audioFileName,
           !storedHistory.contains(where: {
               $0.audioFileName == audioFileName
           }) {
            try? noteAssetStore.deleteAudio(
                fileName: audioFileName
            )
        }
        if let liveNoteID = job.liveNoteID {
            pipelineHistory.removeAll { $0.id == liveNoteID }
            if let deletedAssets = try? pipelineHistoryStore.delete(id: liveNoteID) {
                cleanupDeletedPipelineHistoryAssets(deletedAssets)
            }
        }
        finishTranscriptionJob(job.id)
        refreshAvailableMicrophonesIfNeeded()
        if !isRecording && !isTranscribing && statusText == cancelledStatus {
            scheduleReadyStatusReset(after: 2, matching: [cancelledStatus])
        }
    }

    @MainActor
    private func scheduleShortcutStart(mode: RecordingTriggerMode) {
        cancelPendingShortcutStart(resetMode: false)
        pendingManualCommandInvocation = hotkeyManager.currentPressedModifiers.contains(
            commandModeManualModifier.shortcutModifier
        )
        pendingShortcutStartMode = mode
        // The shortcut pressed first decides the post-processing choice,
        // even if a double tap or an added modifier turns it into Tap to
        // Toggle before the start (#347).
        pendingShortcutStartOrigin = mode
        let delay = shortcutStartDelay

        guard delay > 0 else {
            pendingShortcutStartMode = nil
            if !startRecording(triggerMode: mode, opensNote: true, shortcut: mode) {
                shortcutSessionController.reset()
            }
            return
        }

        // A new start ends any earlier dictation's pending insertion.
        textInsertionTargetID = nil
        let captureInsertionTarget = capturesInsertionTarget
        pendingSelectionSnapshotTask = Task.detached(priority: .userInitiated) { [contextService] in
            contextService.collectSelectionSnapshot(captureInsertionTarget: captureInsertionTarget)
        }

        pendingShortcutStartTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            } catch {
                return
            }

            await MainActor.run { [weak self] in
                guard let self, let pendingMode = self.pendingShortcutStartMode else { return }
                self.pendingShortcutStartTask = nil
                self.pendingShortcutStartMode = nil
                let origin = self.pendingShortcutStartOrigin ?? pendingMode
                if !self.startRecording(triggerMode: pendingMode, opensNote: true, shortcut: origin) {
                    self.shortcutSessionController.reset()
                }
            }
        }
    }

    private func cancelPendingShortcutStart(resetMode: Bool = true) {
        pendingShortcutStartTask?.cancel()
        pendingShortcutStartTask = nil
        pendingSelectionSnapshotTask?.cancel()
        pendingSelectionSnapshotTask = nil
        pendingSelectionSnapshot = nil
        pendingManualCommandInvocation = false
        if resetMode {
            pendingShortcutStartMode = nil
            pendingShortcutStartOrigin = nil
        }
    }

    private func resolveSessionIntent(
        triggerMode: RecordingTriggerMode,
        selectionSnapshot: AppSelectionSnapshot,
        manualCommandRequested: Bool
    ) -> SessionIntent? {
        guard isCommandModeEnabled else {
            return .dictation
        }

        let rawSelectedText = selectionSnapshot.selectedText ?? ""
        let trimmedSelectedText = rawSelectedText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch commandModeStyle {
        case .automatic:
            if !trimmedSelectedText.isEmpty {
                return .command(invocation: .automatic, selectedText: rawSelectedText)
            }
            return .dictation
        case .manual:
            // If the binding IS the manual modifier, the "modifier pressed"
            // signal is the binding's own press. Fall back to plain dictation.
            let activeBinding: ShortcutBinding = (triggerMode == .toggle) ? toggleShortcut : holdShortcut
            if activeBinding.kind == .modifierKey,
               let bindingModifier = ShortcutBinding.modifier(forKeyCode: activeBinding.keyCode),
               bindingModifier == commandModeManualModifier.shortcutModifier {
                return .dictation
            }
            if let message = commandModeManualModifierCollisionMessage(for: commandModeManualModifier) {
                rejectInvalidCommandModeModifier(triggerMode: triggerMode, message: message)
                return nil
            }
            guard manualCommandRequested else {
                return .dictation
            }
            guard !trimmedSelectedText.isEmpty else {
                rejectCommandModeSelectionRequirement(triggerMode: triggerMode)
                return nil
            }
            return .command(invocation: .manual, selectedText: rawSelectedText)
        }
    }

    private func rejectCommandModeSelectionRequirement(triggerMode: RecordingTriggerMode) {
        currentSessionIntent = .dictation
        activeRecordingTriggerMode = nil
        pendingSelectionSnapshot = nil
        pendingManualCommandInvocation = false
        errorMessage = localizedCatalogString("Select text to transform first.")
        statusText = localizedCatalogString("Select text to transform first")
        debugStatusMessage = "Edit mode requires selected text"
        shortcutSessionController.reset()
        if triggerMode == .toggle {
            cancelPendingShortcutStart()
        }
        playAlertSound(named: "Basso")
        scheduleReadyStatusReset(after: 2, matching: [localizedCatalogString("Select text to transform first")])
    }

    private func rejectInvalidCommandModeModifier(triggerMode: RecordingTriggerMode, message: String) {
        currentSessionIntent = .dictation
        activeRecordingTriggerMode = nil
        pendingSelectionSnapshot = nil
        pendingManualCommandInvocation = false
        errorMessage = message
        statusText = localizedCatalogString("Fix Edit Mode modifier")
        debugStatusMessage = "Edit mode modifier conflicts with dictation shortcuts"
        shortcutSessionController.reset()
        if triggerMode == .toggle {
            cancelPendingShortcutStart()
        }
        playAlertSound(named: "Basso")
        scheduleReadyStatusReset(after: 2, matching: [localizedCatalogString("Fix Edit Mode modifier")])
    }

    @MainActor
    private func completePendingRecordingStartTask(_ startRequestID: UUID) {
        pendingRecordingStartCount -= 1
        let permissionRequestOwnsAdmission =
            pendingMicrophonePermissionContext?.startRequestID == startRequestID
            || pendingSpeechPermissionContext?.startRequestID == startRequestID
        if permissionRequestOwnsAdmission {
            if recordingStartAdmissionLifecycle.activeID == startRequestID {
                pendingRecordingStartTask = nil
            }
            return
        }
        if recordingStartAdmissionLifecycle.finish(startRequestID) {
            pendingRecordingStartTask = nil
        }
    }

    @MainActor
    @discardableResult
    private func cancelPendingRecordingStart() -> Bool {
        guard let startRequestID = recordingStartAdmissionLifecycle.activeID else {
            return false
        }
        pendingRecordingStartTask?.cancel()
        pendingRecordingStartTask = nil
        _ = recordingStartAdmissionLifecycle.finish(startRequestID)
        activeRecordingCalendarSnapshot = nil
        activeRecordingTriggerMode = nil
        currentSessionIntent = .dictation
        restoreAudioInterruptionIfNeeded()
        return true
    }

    @MainActor
    @discardableResult
    private func startRecording(
        triggerMode: RecordingTriggerMode,
        opensNote: Bool,
        onStarted: (@MainActor () -> Void)? = nil,
        shortcut: RecordingTriggerMode? = nil
    ) -> Bool {
        guard requireAvailableHistoryForMutation() else { return false }
        guard !isRecording else { return false }
        guard !isAwaitingMicrophonePermission,
              !isAwaitingSpeechRecognitionPermission else {
            return false
        }
        guard physicalAudioStartLifecycle.isIdle else { return false }
        let startRequestID = UUID()
        guard recordingStartAdmissionLifecycle.begin(startRequestID) else {
            return false
        }
        commitSettingsDraftsBeforeRecordingStart()
        activeRecordingStartSource = RecordingStartSource(shortcut: shortcut)
        activeRecordingPostProcessingOverride = ShortcutPostProcessingPreference.override(
            startedBy: shortcut,
            hold: holdShortcutPostProcessingPreference,
            toggle: toggleShortcutPostProcessingPreference
        )
        // "On" needs what turning the switch on needs (an API key, or a
        // ready local model); without it the recording follows the switch.
        if activeRecordingPostProcessingOverride == true,
           !isAIProcessingChoiceReady(postProcessingBackendChoice, for: .postProcessing) {
            activeRecordingPostProcessingOverride = nil
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        os_log(.info, log: recordingLog, "startRecording() entered")
        // Once capture begins and the recording has its note, a recording a
        // person started opens that note in the Note Browser (#549).
        let onRecordingStarted: @MainActor () -> Void = { [weak self] in
            if opensNote, let self, let noteID = self.currentRecordingLiveNoteID {
                self.ownRecordingNoteToOpen = noteID
            }
            onStarted?()
        }

        // 전사 중이면 기존 transcribing overlay/indicator를 정리하고 소유권만 넘긴다.
        if isTranscribing {
            dismissTranscribingOverlay(resetOverlayOwner: true)
            foregroundTranscriptionJobID = nil
        }

        let scheduledSelectionSnapshot = pendingSelectionSnapshot
        let scheduledSelectionSnapshotTask = pendingSelectionSnapshotTask
        let scheduledManualCommandInvocation = pendingManualCommandInvocation
        cancelPendingShortcutStart()

        pendingRecordingStartCount += 1
        let startTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.completePendingRecordingStartTask(startRequestID)
            }
            guard !Task.isCancelled else { return }
            guard recordingStartAdmissionLifecycle.activeID == startRequestID else {
                return
            }
            let manualCommandRequested = scheduledSelectionSnapshot != nil
                ? scheduledManualCommandInvocation
                : hotkeyManager.currentPressedModifiers.contains(commandModeManualModifier.shortcutModifier)
            let preparationSucceeded = await prepareRecordingStart(
                triggerMode: triggerMode,
                selectionSnapshot: scheduledSelectionSnapshot,
                selectionSnapshotTask: scheduledSelectionSnapshotTask,
                manualCommandRequested: manualCommandRequested,
                startedAt: t0
            )
            guard !Task.isCancelled else { return }
            guard recordingStartAdmissionLifecycle.activeID == startRequestID else {
                return
            }
            guard preparationSucceeded else {
                activeRecordingCalendarSnapshot = nil
                return
            }
            guard requireAvailableHistoryForMutation() else {
                activeRecordingCalendarSnapshot = nil
                return
            }
            let accessibleAudioSelection = await accessibleCurrentRecordingAudioSelection(
                startRequestID: startRequestID,
                onStarted: onRecordingStarted
            )
            guard !Task.isCancelled else { return }
            guard recordingStartAdmissionLifecycle.activeID == startRequestID else {
                return
            }
            guard let audioSelection = accessibleAudioSelection else {
                if !isAwaitingMicrophonePermission {
                    activeRecordingCalendarSnapshot = nil
                }
                return
            }
            guard requireAvailableHistoryForMutation() else {
                activeRecordingCalendarSnapshot = nil
                return
            }
            os_log(.info, log: recordingLog, "audio input access check passed: %.3fms", (CFAbsoluteTimeGetCurrent() - t0) * 1000)
            if AudioInputDevice.isMicrophoneOnly(audioSelection.inputID) {
                applyAudioInterruptionIfNeeded()
            }
            beginRecording(
                startRequestID: startRequestID,
                triggerMode: triggerMode,
                audioSelection: audioSelection,
                onStarted: onRecordingStarted
            )
            os_log(.info, log: recordingLog, "startRecording() finished: %.3fms", (CFAbsoluteTimeGetCurrent() - t0) * 1000)
        }
        pendingRecordingStartTask = startTask
        return true
    }

    /// Whether the configured recording flow will actually exercise Accessibility.
    /// Auto-paste synthesizes a Cmd+V keystroke and command mode reads the
    /// frontmost app's selected text — both require AX. Pure dictation that only
    /// copies to the clipboard (auto-paste off, command mode off) does not, so
    /// MCP / Rec-button / calendar recordings can proceed without it.
    ///
    /// Note: the global hotkey's event tap also needs AX, but that is a separate
    /// concern — we intentionally don't gate on whether a shortcut is bound here.
    var requiresAccessibility: Bool {
        transcriptionEnabled && (!disableAutoPaste || isCommandModeEnabled)
    }

    /// What an in-app start uses in place of the front app's selection.
    private static let inAppStartSelectionSnapshot = AppSelectionSnapshot(
        appName: nil,
        bundleIdentifier: nil,
        windowTitle: nil,
        selectedText: nil
    )

    @MainActor
    private func prepareRecordingStart(
        triggerMode: RecordingTriggerMode,
        selectionSnapshot: AppSelectionSnapshot? = nil,
        selectionSnapshotTask: Task<AppSelectionSnapshot, Never>? = nil,
        manualCommandRequested: Bool? = nil,
        startedAt: CFAbsoluteTime? = nil
    ) async -> Bool {
        activeRecordingTriggerMode = triggerMode
        textInsertionTargetID = nil
        activeTextInsertionTarget = nil
        activeOriginalFieldInsertionEnabled = false
        if !transcriptionEnabled {
            currentSessionIntent = .dictation
            overlayManager.setRecordingTriggerMode(triggerMode, animated: false)
            return true
        }
        guard !currentNoteBrowserTranscriptionChoice.usesCloudAPI
            || hasTranscriptionAPIKey else {
            let issue = QuillUserIssueRecord(code: .providerConfigurationInvalid)
            errorMessage = issue.presentation().compactMessage
            statusText = localizedCatalogString("API key required")
            debugStatusMessage = "Cloud transcription requires provider configuration"
            activeRecordingTriggerMode = nil
            currentSessionIntent = .dictation
            shortcutSessionController.reset()
            openProviderSettings()
            return false
        }

        let isAccessibilityTrusted = AXIsProcessTrusted()
        hasAccessibility = isAccessibilityTrusted
        guard isAccessibilityTrusted || !requiresAccessibility else {
            errorMessage = localizedCatalogString("Accessibility permission required. Grant access in System Settings > Privacy & Security > Accessibility.")
            statusText = localizedCatalogString("No Accessibility")
            activeRecordingTriggerMode = nil
            currentSessionIntent = .dictation
            shortcutSessionController.reset()
            openAccessibilitySettings()
            return false
        }
        if let startedAt {
            os_log(.info, log: recordingLog, "accessibility check passed: %.3fms", (CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
        }

        // A recording started inside the app never reads the front app's
        // selection, so it always records normally (#556).
        let readsSelection = activeRecordingStartSource.readsFrontmostSelection
        let resolvedSelectionSnapshot: AppSelectionSnapshot
        if !readsSelection {
            resolvedSelectionSnapshot = Self.inAppStartSelectionSnapshot
        } else if let selectionSnapshot {
            resolvedSelectionSnapshot = selectionSnapshot
        } else if let selectionSnapshotTask {
            resolvedSelectionSnapshot = await selectionSnapshotTask.value
        } else {
            let captureInsertionTarget = capturesInsertionTarget
            resolvedSelectionSnapshot = await Task.detached(priority: .userInitiated) { [contextService] in
                contextService.collectSelectionSnapshot(captureInsertionTarget: captureInsertionTarget)
            }.value
        }
        // A start cancelled while its snapshot was read must not write over
        // the recording that started meanwhile.
        guard !Task.isCancelled else { return false }
        // No selection may mean the app's tree wasn't ready: ask again, for
        // the next press.
        if readsSelection, resolvedSelectionSnapshot.selectedText == nil {
            prepareForegroundApplicationForEditMode(matching: resolvedSelectionSnapshot)
        }
        // The insertion mode and target are fixed for this recording now, so
        // changing the setting later doesn't redirect it.
        activeOriginalFieldInsertionEnabled = resolvedSelectionSnapshot.usesOriginalFieldInsertion
        activeTextInsertionTarget = activeOriginalFieldInsertionEnabled ? resolvedSelectionSnapshot.textInsertionTarget : nil
        textInsertionTargetID = activeTextInsertionTarget?.identifier
        let manualCommandRequested = manualCommandRequested
            ?? hotkeyManager.currentPressedModifiers.contains(commandModeManualModifier.shortcutModifier)
        // An in-app start skips Edit Mode's checks too, so a manual-modifier
        // collision can't refuse it.
        let sessionIntent: SessionIntent?
        if readsSelection {
            sessionIntent = resolveSessionIntent(
                triggerMode: triggerMode,
                selectionSnapshot: resolvedSelectionSnapshot,
                manualCommandRequested: manualCommandRequested
            )
        } else {
            sessionIntent = .dictation
        }
        guard let resolvedIntent = sessionIntent else { return false }

        if resolvedIntent.isCommandMode {
            guard ensureScreenCaptureAccess() else { return false }
            if let startedAt {
                os_log(.info, log: recordingLog, "screen capture check passed: %.3fms", (CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
            }
        } else {
            hasScreenRecordingPermission = hasScreenCapturePermission()
        }

        currentSessionIntent = resolvedIntent
        overlayManager.setRecordingTriggerMode(triggerMode, animated: false)
        return true
    }

    static func currentSpeechRecognitionAuthorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    var hasSpeechRecognitionPermission: Bool {
        speechRecognitionAuthorizationStatus == .authorized
    }

    @MainActor
    func refreshSpeechRecognitionAuthorizationStatus() {
        speechRecognitionAuthorizationStatus = Self.currentSpeechRecognitionAuthorizationStatus()
    }

    @MainActor
    func requestSpeechRecognitionAccess(completion: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        let status = SFSpeechRecognizer.authorizationStatus()
        switch status {
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { [weak self] status in
                Task { @MainActor [weak self] in
                    self?.speechRecognitionAuthorizationStatus = status
                    completion?(status == .authorized)
                }
            }
        case .denied, .restricted:
            speechRecognitionAuthorizationStatus = status
            openPrivacySettingsPane("Privacy_SpeechRecognition")
            completion?(false)
        case .authorized:
            speechRecognitionAuthorizationStatus = status
            completion?(true)
        @unknown default:
            speechRecognitionAuthorizationStatus = status
            completion?(false)
        }
    }

    @MainActor
    func showSpeechRecognitionPermissionAlert() {

        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Speech Recognition Permission Required")
        alert.informativeText = localizedCatalogString("Quill cannot use Apple Live transcription without Speech Recognition access.\n\nGo to System Settings > Privacy & Security > Speech Recognition and enable Quill.")
        alert.alertStyle = .critical
        alert.addButton(withTitle: localizedCatalogString("Open System Settings"))
        alert.addButton(withTitle: localizedCatalogString("Dismiss"))
        alert.icon = NSImage(systemSymbolName: "waveform.badge.mic", accessibilityDescription: nil)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openPrivacySettingsPane("Privacy_SpeechRecognition")
        }
    }

    @MainActor
    private func prepareForSpeechRecognitionPermissionPrompt(
        startRequestID: UUID,
        triggerMode: RecordingTriggerMode,
        selectionSnapshot: AppSelectionSnapshot?,
        manualCommandRequested: Bool?,
        onStarted: (@MainActor () -> Void)?
    ) {
        pendingRecordingStartCount += 1
        isAwaitingSpeechRecognitionPermission = true
        pendingSpeechPermissionContext = PendingRecordingPermissionContext(
            startRequestID: startRequestID,
            triggerMode: triggerMode,
            selectionSnapshot: selectionSnapshot,
            manualCommandRequested: manualCommandRequested,
            onStarted: onStarted
        )
        hotkeyManager.stop()
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        activeRecordingID = nil
        activeRecordingTranscriptionEnabled = nil
        cancelRecordingInitializationTimer()
        clearAudioRecorderCallbacks()
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()
        dismissTranscribingOverlay()
    }

    private func ensureScreenCaptureAccess() -> Bool {
        let granted = hasScreenCapturePermission()
        hasScreenRecordingPermission = granted
        guard granted else {
            let message = localizedCatalogString("Screen recording permission not granted. Enable in System Settings > Privacy & Security > Screen Recording.")
            errorMessage = message
            statusText = localizedCatalogString("Screenshot Required")
            activeRecordingTriggerMode = nil
            currentSessionIntent = .dictation
            shortcutSessionController.reset()
            playAlertSound(named: "Basso")
            showScreenshotPermissionAlert(message: localizedCatalogString("Screen Recording access was not granted."))
            return false
        }

        return true
    }

    @MainActor
    private func ensureRecordingInputAccess(
        for selection: RecordingAudioSelection,
        startRequestID: UUID,
        onStarted: (@MainActor () -> Void)?
    ) async -> Bool {
        switch AudioRecordingSource(inputID: selection.inputID) {
        case .microphone:
            return ensureMicrophoneAccess(
                startRequestID: startRequestID,
                onStarted: onStarted
            )
        case .systemAudio:
            return await ensureSystemAudioAccess()
        case .microphoneAndSystemAudio:
            return await ensureSystemDefaultAndSystemAudioAccess(
                startRequestID: startRequestID,
                onStarted: onStarted
            )
        }
    }

    @MainActor
    private func ensureSystemDefaultAndSystemAudioAccess(
        startRequestID: UUID,
        onStarted: (@MainActor () -> Void)?
    ) async -> Bool {
        let microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if microphoneStatus == .notDetermined {
            _ = ensureMicrophoneAccess(
                startRequestID: startRequestID,
                onStarted: onStarted
            )
            return false
        }

        let microphoneGranted = microphoneStatus == .authorized
        guard microphoneGranted else {
            hasScreenRecordingPermission = hasScreenCapturePermission()
            showSystemDefaultAndSystemAudioAccessError()
            return false
        }

        let systemGranted = await requestScreenCapturePermissionForRecordingStart()
        hasScreenRecordingPermission = systemGranted
        guard systemGranted else {
            showSystemDefaultAndSystemAudioAccessError()
            return false
        }

        return true
    }

    @MainActor
    private func showSystemDefaultAndSystemAudioAccessError() {
        let message = localizedCatalogString("Microphone + System Audio recording needs Microphone and Screen & System Audio Recording access. Enable both in System Settings > Privacy & Security.")
        errorMessage = message
        statusText = localizedCatalogString("Microphone + System Audio Required")
        activeRecordingTriggerMode = nil
        currentSessionIntent = .dictation
        shortcutSessionController.reset()
        playAlertSound(named: "Basso")
    }

    @MainActor
    private func ensureSystemAudioAccess() async -> Bool {
        let granted = await requestScreenCapturePermissionForRecordingStart()
        hasScreenRecordingPermission = granted
        guard granted else {
            let message = localizedCatalogString("System Audio recording permission not granted. Enable Screen & System Audio Recording in System Settings > Privacy & Security.")
            errorMessage = message
            statusText = localizedCatalogString("System Audio Required")
            activeRecordingTriggerMode = nil
            currentSessionIntent = .dictation
            shortcutSessionController.reset()
            playAlertSound(named: "Basso")
            showScreenshotPermissionAlert(message: localizedCatalogString("Screen Recording access was not granted."))
            return false
        }
        return true
    }

    @MainActor
    private func ensureMicrophoneAccess(
        startRequestID: UUID,
        onStarted: (@MainActor () -> Void)?
    ) -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            guard let triggerMode = activeRecordingTriggerMode else {
                return false
            }

            prepareForMicrophonePermissionPrompt(
                startRequestID: startRequestID,
                triggerMode: triggerMode,
                selectionSnapshot: activeRecordingStartSource.readsFrontmostSelection
                    ? pendingSelectionSnapshot ?? contextService.collectSelectionSnapshot(
                        captureInsertionTarget: capturesInsertionTarget
                    )
                    : Self.inAppStartSelectionSnapshot,
                manualCommandRequested: currentSessionIntent.isManualCommand,
                onStarted: onStarted
            )
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let strongSelf = self else { return }
                    let pendingContext = strongSelf.pendingMicrophonePermissionContext
                    strongSelf.pendingMicrophonePermissionContext = nil
                    strongSelf.isAwaitingMicrophonePermission = false
                    strongSelf.restartHotkeyMonitoring()

                    guard let pendingContext else {
                        if strongSelf.pendingRecordingStartCount > 0 {
                            strongSelf.pendingRecordingStartCount -= 1
                        }
                        return
                    }
                    guard strongSelf.recordingStartAdmissionLifecycle.activeID
                            == pendingContext.startRequestID else {
                        strongSelf.completePendingRecordingStartTask(
                            pendingContext.startRequestID
                        )
                        return
                    }
                    if granted {
                        strongSelf.errorMessage = nil
                        if pendingContext.triggerMode == .toggle {
                            let resumeTask = Task { @MainActor [weak strongSelf] in
                                guard let strongSelf else { return }
                                defer {
                                    strongSelf.completePendingRecordingStartTask(
                                        pendingContext.startRequestID
                                    )
                                }
                                guard strongSelf.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                let preparationSucceeded = await strongSelf.prepareRecordingStart(
                                    triggerMode: .toggle,
                                    selectionSnapshot: pendingContext.selectionSnapshot,
                                    manualCommandRequested: pendingContext.manualCommandRequested
                                )
                                guard strongSelf.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                guard preparationSucceeded else { return }
                                guard strongSelf.requireAvailableHistoryForMutation() else {
                                    strongSelf.activeRecordingCalendarSnapshot = nil
                                    return
                                }
                                let accessibleAudioSelection = await strongSelf
                                    .accessibleCurrentRecordingAudioSelection(
                                        startRequestID: pendingContext.startRequestID,
                                        onStarted: pendingContext.onStarted
                                    )
                                guard strongSelf.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                guard let audioSelection = accessibleAudioSelection else {
                                    return
                                }
                                guard strongSelf.requireAvailableHistoryForMutation() else {
                                    strongSelf.activeRecordingCalendarSnapshot = nil
                                    return
                                }
                                strongSelf.shortcutSessionController.beginManual(mode: .toggle)
                                if AudioInputDevice.isMicrophoneOnly(audioSelection.inputID) {
                                    strongSelf.applyAudioInterruptionIfNeeded()
                                }
                                strongSelf.beginRecording(
                                    startRequestID: pendingContext.startRequestID,
                                    triggerMode: .toggle,
                                    audioSelection: audioSelection,
                                    onStarted: pendingContext.onStarted
                                )
                            }
                            strongSelf.pendingRecordingStartTask = resumeTask
                        } else {
                            strongSelf.currentSessionIntent = .dictation
                            strongSelf.statusText = localizedCatalogString("Microphone access granted. Press and hold again to record.")
                            strongSelf.scheduleReadyStatusReset(
                                after: 2,
                                matching: [localizedCatalogString("Microphone access granted. Press and hold again to record.")]
                            )
                            strongSelf.completePendingRecordingStartTask(
                                pendingContext.startRequestID
                            )
                        }
                    } else {
                        strongSelf.activeRecordingCalendarSnapshot = nil
                        strongSelf.errorMessage = localizedCatalogString("Microphone permission denied. Grant access in System Settings > Privacy & Security > Microphone.")
                        strongSelf.statusText = localizedCatalogString("No Microphone")
                        strongSelf.activeRecordingTriggerMode = nil
                        strongSelf.currentSessionIntent = .dictation
                        strongSelf.shortcutSessionController.reset()
                        strongSelf.showMicrophonePermissionAlert()
                        strongSelf.completePendingRecordingStartTask(
                            pendingContext.startRequestID
                        )
                    }
                }
            }
            return false
        default:
            errorMessage = localizedCatalogString("Microphone permission denied. Grant access in System Settings > Privacy & Security > Microphone.")
            statusText = localizedCatalogString("No Microphone")
            activeRecordingTriggerMode = nil
            currentSessionIntent = .dictation
            shortcutSessionController.reset()
            showMicrophonePermissionAlert()
            return false
        }
    }

    @MainActor
    private func prepareForMicrophonePermissionPrompt(
        startRequestID: UUID,
        triggerMode: RecordingTriggerMode,
        selectionSnapshot: AppSelectionSnapshot?,
        manualCommandRequested: Bool?,
        onStarted: (@MainActor () -> Void)?
    ) {
        pendingRecordingStartCount += 1
        isAwaitingMicrophonePermission = true
        pendingMicrophonePermissionContext = PendingRecordingPermissionContext(
            startRequestID: startRequestID,
            triggerMode: triggerMode,
            selectionSnapshot: selectionSnapshot,
            manualCommandRequested: manualCommandRequested,
            onStarted: onStarted
        )
        hotkeyManager.stop()
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        cancelRecordingInitializationTimer()
        clearAudioRecorderCallbacks()
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()
        dismissTranscribingOverlay()
    }

    private func applyAudioInterruptionIfNeeded() {
        guard dictationAudioInterruptionEnabled, activeAudioInterruption == nil else { return }

        let wasMuted = SystemAudioStatus.isDefaultOutputMuted()
        if wasMuted {
            activeAudioInterruption = .muted(previouslyMuted: true)
        } else if SystemAudioStatus.setDefaultOutputMuted(true) {
            UserDefaults.standard.set(true, forKey: pendingMutedAudioRestoreStorageKey)
            activeAudioInterruption = .muted(previouslyMuted: false)
        }
    }

    private func restoreAudioInterruptionIfNeeded() {
        guard let activeAudioInterruption else { return }
        self.activeAudioInterruption = nil

        switch activeAudioInterruption {
        case .muted(let previouslyMuted):
            if !previouslyMuted {
                _ = SystemAudioStatus.setDefaultOutputMuted(false)
                UserDefaults.standard.removeObject(forKey: pendingMutedAudioRestoreStorageKey)
            }
        }
    }

    @MainActor
    private func markRecordingStarted(_ date: Date) {
        guard isRecording, activeRecordingTriggerMode != nil else { return }
        activeRecordingStartedAt = date
        overlayManager.setRecordingStartedAt(date)
    }

    @MainActor
    private func beginRecording(
        startRequestID: UUID,
        triggerMode: RecordingTriggerMode,
        audioSelection: RecordingAudioSelection,
        onStarted: (@MainActor () -> Void)? = nil
    ) {
        guard recordingStartAdmissionLifecycle.activeID == startRequestID,
              physicalAudioStartLifecycle.isIdle else {
            return
        }
        os_log(.info, log: recordingLog, "beginRecording() entered")
        clearPendingOverlayDismissToken()
        overlayTranscriptionID = UUID()
        errorMessage = nil
        let audioInputID = audioSelection.inputID
        let recordingSessionID = UUID()
        activeRecordingID = recordingSessionID
        let supportsLiveTranscription = AudioRecordingSource(
            inputID: audioInputID
        ).supportsLiveTranscription
        activeRecordingTranscriptionEnabled = transcriptionEnabled
        let shouldTranscribe = shouldTranscribeActiveRecording

        if shouldTranscribe,
           supportsLiveTranscription,
           useLocalTranscription,
           localTranscriptionModel.isAppleSpeech {
            refreshSpeechRecognitionAuthorizationStatus()
            switch speechRecognitionAuthorizationStatus {
            case .authorized:
                break
            case .notDetermined:
                guard let triggerMode = activeRecordingTriggerMode else {
                    activeRecordingID = nil
                    activeRecordingTranscriptionEnabled = nil
                    return
                }
                prepareForSpeechRecognitionPermissionPrompt(
                    startRequestID: startRequestID,
                    triggerMode: triggerMode,
                    selectionSnapshot: pendingSelectionSnapshot,
                    manualCommandRequested: currentSessionIntent.isManualCommand,
                    onStarted: onStarted
                )
                requestSpeechRecognitionAccess { [weak self] granted in
                    guard let self else { return }
                    let pendingContext = self.pendingSpeechPermissionContext
                    self.pendingSpeechPermissionContext = nil
                    self.isAwaitingSpeechRecognitionPermission = false
                    self.restartHotkeyMonitoring()

                    guard let pendingContext else {
                        if self.pendingRecordingStartCount > 0 {
                            self.pendingRecordingStartCount -= 1
                        }
                        return
                    }
                    guard self.recordingStartAdmissionLifecycle.activeID
                            == pendingContext.startRequestID else {
                        self.completePendingRecordingStartTask(
                            pendingContext.startRequestID
                        )
                        return
                    }
                    if granted {
                        self.errorMessage = nil
                        if pendingContext.triggerMode == .toggle {
                            let resumeTask = Task { @MainActor [weak self] in
                                guard let self else { return }
                                defer {
                                    self.completePendingRecordingStartTask(
                                        pendingContext.startRequestID
                                    )
                                }
                                guard self.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                let preparationSucceeded = await self.prepareRecordingStart(
                                    triggerMode: .toggle,
                                    selectionSnapshot: pendingContext.selectionSnapshot,
                                    manualCommandRequested: pendingContext.manualCommandRequested
                                )
                                guard self.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                guard preparationSucceeded else { return }
                                guard self.requireAvailableHistoryForMutation() else {
                                    self.activeRecordingCalendarSnapshot = nil
                                    return
                                }
                                let accessibleAudioSelection = await self
                                    .accessibleCurrentRecordingAudioSelection(
                                        startRequestID: pendingContext.startRequestID,
                                        onStarted: pendingContext.onStarted
                                    )
                                guard self.recordingStartAdmissionLifecycle.activeID
                                        == pendingContext.startRequestID else {
                                    return
                                }
                                guard let audioSelection = accessibleAudioSelection else {
                                    return
                                }
                                guard self.requireAvailableHistoryForMutation() else {
                                    self.activeRecordingCalendarSnapshot = nil
                                    return
                                }
                                self.shortcutSessionController.beginManual(mode: .toggle)
                                if AudioInputDevice.isMicrophoneOnly(audioSelection.inputID) {
                                    self.applyAudioInterruptionIfNeeded()
                                }
                                self.beginRecording(
                                    startRequestID: pendingContext.startRequestID,
                                    triggerMode: .toggle,
                                    audioSelection: audioSelection,
                                    onStarted: pendingContext.onStarted
                                )
                            }
                            self.pendingRecordingStartTask = resumeTask
                        } else {
                            self.currentSessionIntent = .dictation
                            self.restoreAudioInterruptionIfNeeded()
                            self.statusText = localizedCatalogString("Speech Recognition access granted. Press and hold again to record.")
                            self.scheduleReadyStatusReset(
                                after: 2,
                                matching: [localizedCatalogString("Speech Recognition access granted. Press and hold again to record.")]
                            )
                            self.completePendingRecordingStartTask(
                                pendingContext.startRequestID
                            )
                        }
                    } else {
                        self.restoreAudioInterruptionIfNeeded()
                        self.activeRecordingCalendarSnapshot = nil
                        self.activeRecordingID = nil
                        self.errorMessage = localizedCatalogString("Speech Recognition permission is required for Apple Live transcription. Enable it in System Settings > Privacy & Security > Speech Recognition.")
                        self.statusText = localizedCatalogString("No Speech Recognition")
                        self.activeRecordingTriggerMode = nil
                        self.currentSessionIntent = .dictation
                        self.shortcutSessionController.reset()
                        self.showSpeechRecognitionPermissionAlert()
                        self.completePendingRecordingStartTask(
                            pendingContext.startRequestID
                        )
                    }
                }
                return
            default:
                isRecording = false
                activeRecordingCalendarSnapshot = nil
                activeRecordingID = nil
                activeRecordingTranscriptionEnabled = nil
                syncCriticalDictationActivity()
                restoreAudioInterruptionIfNeeded()
                activeRecordingTriggerMode = nil
                currentSessionIntent = .dictation
                shortcutSessionController.reset()
                errorMessage = localizedCatalogString("Speech Recognition permission is required for Apple Live transcription. Enable it in System Settings > Privacy & Security > Speech Recognition.")
                statusText = localizedCatalogString("No Speech Recognition")
                showSpeechRecognitionPermissionAlert()
                return
            }
        }

        guard physicalAudioStartLifecycle.begin(recordingSessionID) else {
            activeRecordingID = nil
            activeRecordingTranscriptionEnabled = nil
            return
        }
        isRecording = true
        overlayManager.beginDegradedCombinedCaptureNoticeSession(recordingSessionID)
        syncCriticalDictationActivity()
        meetingReminderOverlayManager.refreshVisibleReminder()
        statusText = localizedCatalogString("Starting...")
        hasShownScreenshotPermissionAlert = false

        // Show initializing dots only if engine takes longer than 0.2s to start
        var overlayShown = false
        cancelRecordingInitializationTimer()
        let initTimer = DispatchSource.makeTimerSource(queue: .main)
        recordingInitializationTimer = initTimer
        initTimer.schedule(deadline: .now() + 0.2)
        initTimer.setEventHandler { [weak self] in
            guard let self,
                  !overlayShown,
                  self.isCurrentRecordingSession(recordingSessionID) else { return }
            overlayShown = true
            os_log(.info, log: recordingLog, "engine slow — showing initializing overlay")
            self.clearPendingOverlayDismissToken()
            self.overlayManager.showInitializing(
                mode: self.activeRecordingTriggerMode ?? triggerMode,
                isCommandMode: self.currentSessionIntent.isCommandMode
            )
            self.meetingReminderOverlayManager.refreshVisibleReminder()
        }
        initTimer.resume()

        activeAudioInputID = audioInputID
        refreshOverlayInputOptions()
        overlayManager.setRecordingStartedAt(nil)
        configureSelectedAudioRecorderCallbacks(
            inputID: audioInputID,
            onReady: { [weak self] in
                DispatchQueue.main.async {
                    guard let self,
                          self.isCurrentRecordingSession(recordingSessionID) else { return }
                    self.checkpointCombinedRecordingJournalAfterFirstReady(
                        inputID: audioInputID,
                        sessionID: recordingSessionID
                    )
                    self.cancelRecordingInitializationTimer()
                    os_log(.info, log: recordingLog, "first real audio — transitioning to waveform")
                    self.statusText = localizedCatalogString("Recording...")
                    self.clearPendingOverlayDismissToken()
                    if overlayShown {
                        self.overlayManager.transitionToRecording(
                            mode: self.activeRecordingTriggerMode ?? triggerMode,
                            isCommandMode: self.currentSessionIntent.isCommandMode,
                            noticeSessionID: recordingSessionID
                        )
                    } else {
                        self.overlayManager.showRecording(
                            mode: self.activeRecordingTriggerMode ?? triggerMode,
                            isCommandMode: self.currentSessionIntent.isCommandMode,
                            noticeSessionID: recordingSessionID
                        )
                    }
                    self.meetingReminderOverlayManager.refreshVisibleReminder()
                    overlayShown = true
                    self.playAlertSound(named: "Tink")
                }
            },
            onFailure: { [weak self] error in
                DispatchQueue.main.async {
                    guard let self,
                          self.isCurrentRecordingSession(recordingSessionID) else { return }
                    self.cancelRecordingInitializationTimer()
                    self.handleRecordingFailure(error)
                }
            },
            onDegraded: { [weak self] degradedSource in
                DispatchQueue.main.async {
                    guard let self,
                          self.isCurrentRecordingSession(recordingSessionID) else { return }
                    if let controller = self.activeSegmentedJournalController,
                       controller.recordingID == recordingSessionID {
                        do {
                            try self.markDegradedJournalSourceUnavailableDuringRecording(
                                controller: controller,
                                degradedSource: degradedSource
                            )
                        } catch {
                            self.reportRecordingJournalCheckpointFailure(error)
                        }
                    }
                    self.reconcileDegradedCombinedCaptureNotice(
                        degradedSource,
                        sessionID: recordingSessionID
                    )
                }
            }
        )

        if shouldTranscribe, supportsLiveTranscription {
            startRealtimeStreamingIfEnabled()
        }

        // Start engine on background thread so UI isn't blocked
        if shouldTranscribe,
           supportsLiveTranscription,
           useLocalTranscription,
           let transcriber = localTranscriptionModel.makeLiveTranscriber() {
            let liveTranscriptionModel = localTranscriptionModel
            let liveTranscriptionLocale = transcriptionLanguage.sfSpeechLocale
            // Live transcription: initialize before recording starts so the request is ready
            // to receive buffers from the very first sample
            Task { @MainActor [weak self] in
                guard let self else { return }
                var didPublishLiveTranscriber = false
                do {
                    try await transcriber.start(locale: liveTranscriptionLocale)
                    guard self.isCurrentRecordingSession(recordingSessionID) else {
                        transcriber.cancel()
                        self.finishPhysicalAudioStart(recordingSessionID)
                        return
                    }
                    // 녹음 시작 전 예비 노트를 생성해 Note Browser에 즉시 표시
                    let liveID = recordingSessionID
                    self.currentRecordingLiveNoteID = liveID
                    self.liveTranscriptionSession = LiveTranscriptionSession(
                        model: liveTranscriptionModel,
                        locale: liveTranscriptionLocale
                    )
                    self.attachLiveTranscriber(
                        transcriber,
                        recordingSessionID: recordingSessionID,
                        liveNoteID: liveID
                    )
                    didPublishLiveTranscriber = true
                    self.createLiveNote(jobID: liveID, noteID: liveID)

                    let t0 = CFAbsoluteTimeGetCurrent()
                    if transcriber.handlesRecording {
                        // AVAudioEngine이 transcriber.start()에서 이미 시작됨 — 녹음 UI만 트리거
                        let actualRecordingStartedAt = Date()
                        guard self.isCurrentRecordingSession(recordingSessionID) else {
                            self.takeLiveTranscriberIfOwned(transcriber)?.cancel()
                            self.finishPhysicalAudioStart(recordingSessionID)
                            return
                        }
                        self.markRecordingStarted(actualRecordingStartedAt)
                        onStarted?()
                        self.finishPhysicalAudioStart(recordingSessionID)
                        self.audioRecorder.onRecordingReady?()
                    } else {
                        let degradedSource = try await self.startSelectedAudioRecorder(
                            selection: audioSelection,
                            sessionID: recordingSessionID
                        )
                        let actualRecordingStartedAt = Date()
                        guard self.isCurrentRecordingSession(recordingSessionID) else {
                            self.rollbackStalePhysicalAudioStart(
                                operationID: recordingSessionID,
                                inputID: audioInputID,
                                liveTranscriber: self.takeLiveTranscriberIfOwned(transcriber)
                            )
                            return
                        }
                        self.finishPhysicalAudioStart(recordingSessionID)
                        self.markRecordingStarted(actualRecordingStartedAt)
                        onStarted?()
                        self.reconcileDegradedCombinedCaptureNotice(
                            degradedSource,
                            sessionID: recordingSessionID
                        )
                        os_log(.info, log: recordingLog, "selected audio recorder start done: %.3fms", (CFAbsoluteTimeGetCurrent() - t0) * 1000)
                    }
                    guard self.isCurrentRecordingSession(recordingSessionID) else { return }
                    if shouldTranscribe {
                        self.startContextCapture()
                    }
                    if !transcriber.handlesRecording {
                        self.audioLevelCancellable = self.activeRecorderAudioLevelPublisher(inputID: audioInputID)
                            .receive(on: DispatchQueue.main)
                            .sink { [weak self] level in
                                guard let self,
                                      self.isCurrentRecordingSession(recordingSessionID) else { return }
                                self.overlayManager.updateAudioLevel(level)
                            }
                        self.resumeRecordingInputHints(
                            inputID: audioInputID,
                            sessionID: recordingSessionID
                        )
                    }
                } catch {
                    self.cancelRecordingInitializationTimer()
                    let transcriberToCancel = didPublishLiveTranscriber
                        ? self.takeLiveTranscriberIfOwned(transcriber)
                        : transcriber
                    guard self.isCurrentRecordingSession(recordingSessionID) else {
                        self.rollbackStalePhysicalAudioStart(
                            operationID: recordingSessionID,
                            inputID: audioInputID,
                            liveTranscriber: transcriberToCancel
                        )
                        return
                    }
                    transcriberToCancel?.cancel()
                    self.finishPhysicalAudioStart(recordingSessionID)
                    self.handleRecordingFailure(error)
                }
            }
        } else {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let t0 = CFAbsoluteTimeGetCurrent()
                do {
                    let degradedSource = try await self.startSelectedAudioRecorder(
                        selection: audioSelection,
                        sessionID: recordingSessionID
                    )
                    let actualRecordingStartedAt = Date()
                    os_log(.info, log: recordingLog, "selected audio recorder start done: %.3fms", (CFAbsoluteTimeGetCurrent() - t0) * 1000)
                    guard self.isCurrentRecordingSession(recordingSessionID) else {
                        self.rollbackStalePhysicalAudioStart(
                            operationID: recordingSessionID,
                            inputID: audioInputID
                        )
                        return
                    }
                    self.finishPhysicalAudioStart(recordingSessionID)
                    self.markRecordingStarted(actualRecordingStartedAt)
                    self.createRecordingNoteIfNeeded(recordingSessionID: recordingSessionID)
                    onStarted?()
                    if shouldTranscribe {
                        self.startContextCapture()
                    }
                    self.audioLevelCancellable = self.activeRecorderAudioLevelPublisher(inputID: audioInputID)
                        .receive(on: DispatchQueue.main)
                        .sink { [weak self] level in
                            guard let self,
                                  self.isCurrentRecordingSession(recordingSessionID) else { return }
                            self.overlayManager.updateAudioLevel(level)
                        }
                    self.resumeRecordingInputHints(
                        inputID: audioInputID,
                        sessionID: recordingSessionID
                    )
                    self.reconcileDegradedCombinedCaptureNotice(
                        degradedSource,
                        sessionID: recordingSessionID
                    )
                } catch {
                    self.cancelRecordingInitializationTimer()
                    guard self.isCurrentRecordingSession(recordingSessionID) else {
                        self.rollbackStalePhysicalAudioStart(
                            operationID: recordingSessionID,
                            inputID: audioInputID
                        )
                        return
                    }
                    self.finishPhysicalAudioStart(recordingSessionID)
                    self.handleRecordingFailure(error)
                }
            }
        }
    }

    @MainActor
    private func handleRecordingFailure(_ error: Error) {
        cancelRecordingInitializationTimer()
        preserveActiveSegmentedJournalForRecovery()
        clearAudioRecorderCallbacks()
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()
        contextCaptureTask?.cancel()
        contextCaptureTask = nil
        capturedContext = nil
        activeRecordingStartedAt = nil
        activeRecordingCalendarSnapshot = nil
        activeRecordingTranscriptionEnabled = nil
        if let liveNoteID = currentRecordingLiveNoteID {
            currentRecordingLiveNoteID = nil
            pipelineHistory.removeAll { $0.id == liveNoteID }
            if let deletedAssets = try? pipelineHistoryStore.delete(id: liveNoteID) {
                cleanupDeletedPipelineHistoryAssets(deletedAssets)
            }
        }
        tearDownRealtimeService()
        restoreAudioInterruptionIfNeeded()
        isRecording = false
        cleanupActiveAudioRecordersIfIdle()
        syncCriticalDictationActivity()
        transcribingIndicatorTask?.cancel()
        transcribingIndicatorTask = nil
        refreshTranscribingState()
        activeRecordingTriggerMode = nil
        currentSessionIntent = .dictation
        shortcutSessionController.reset()
        let issue = userIssue(
            for: error,
            fallbackCode: .recordingInputFailed
        )
        errorMessage = issue.record.presentation().compactMessage
        statusText = localizedCatalogString("Error")
        dismissTranscribingOverlay()
        refreshAvailableMicrophonesIfNeeded()
    }

    private func userIssue(
        for error: Error,
        fallbackCode: QuillUserIssueCode = .unknown,
        localBackend: String? = nil,
        modelID: String? = nil
    ) -> QuillUserIssueError {
        if let issue = error as? QuillUserIssueError {
            return issue
        }
        if let code = Self.urlErrorCode(in: error) {
            return QuillUserIssueError.cloudTransport(
                URLError(code),
                providerHost: URL(string: resolvedTranscriptionBaseURL)?.host,
                modelID: modelID ?? resolvedStandardTranscriptionModelID
            )
        }
        let nsError = error as NSError
        return QuillUserIssueError(
            record: QuillUserIssueRecord(
                code: fallbackCode,
                context: QuillUserIssueContext(
                    providerHost: localBackend == nil
                        ? URL(string: resolvedTranscriptionBaseURL)?.host
                        : nil,
                    modelID: modelID,
                    localBackend: localBackend
                )
            ),
            privateDiagnostic: "\(nsError.domain) \(nsError.code)"
        )
    }

    /// Find a `URLError.Code` anywhere in the error's underlying-error chain,
    /// so a wrapped transport error is still classified by its root cause.
    private static func urlErrorCode(in error: Error) -> URLError.Code? {
        var current: Error? = error
        var depth = 0
        while let err = current, depth < 8 {
            if let urlError = err as? URLError {
                return urlError.code
            }
            let nsError = err as NSError
            if nsError.domain == NSURLErrorDomain {
                return URLError.Code(rawValue: nsError.code)
            }
            current = nsError.userInfo[NSUnderlyingErrorKey] as? Error
            depth += 1
        }
        return nil
    }

    func showMicrophonePermissionAlert() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.showMicrophonePermissionAlert()
            }
            return
        }

        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Microphone Permission Required")
        alert.informativeText = localizedCatalogString("Quill cannot record audio without Microphone access.\n\nGo to System Settings > Privacy & Security > Microphone and enable Quill.")
        alert.alertStyle = .critical
        alert.addButton(withTitle: localizedCatalogString("Open System Settings"))
        alert.addButton(withTitle: localizedCatalogString("Dismiss"))
        alert.icon = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            openMicrophoneSettings()
        }
    }


    private func precomputeMacros() {
        precomputedMacros = voiceMacros.map { macro in
            PrecomputedMacro(
                original: macro,
                normalizedCommand: Self.normalize(macro.command)
            )
        }
    }

    private static func normalize(_ text: String) -> String {
        let lowercased = text.lowercased()
        let strippedPunctuation = lowercased.components(separatedBy: CharacterSet.punctuationCharacters).joined()
        return strippedPunctuation.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseTranscriptCommands(
        from transcript: String,
        pressEnterCommandEnabled: Bool
    ) -> TranscriptCommandParsingResult {
        guard pressEnterCommandEnabled else {
            return TranscriptCommandParsingResult(
                transcript: transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                shouldPressEnterAfterPaste: false
            )
        }

        let fullRange = NSRange(transcript.startIndex..<transcript.endIndex, in: transcript)
        guard
            let match = trailingPressEnterCommandPattern.firstMatch(in: transcript, range: fullRange),
            let commandRange = Range(match.range, in: transcript)
        else {
            return TranscriptCommandParsingResult(
                transcript: transcript.trimmingCharacters(in: .whitespacesAndNewlines),
                shouldPressEnterAfterPaste: false
            )
        }

        var strippedTranscript = transcript
        strippedTranscript.removeSubrange(commandRange)

        return TranscriptCommandParsingResult(
            transcript: strippedTranscript.trimmingCharacters(in: .whitespacesAndNewlines),
            shouldPressEnterAfterPaste: true
        )
    }

    private static func statusMessage(
        for outcome: TranscriptProcessingOutcome,
        parsedTranscript: TranscriptCommandParsingResult,
        isRetry: Bool = false
    ) -> String {
        let status = outcome.statusMessage(isRetry: isRetry)
        guard parsedTranscript.shouldPressEnterAfterPaste else { return status }
        return "\(status); detected press enter command"
    }

    func playAlertSound(named name: String) {
        guard alertSoundsEnabled else { return }

        let sound = NSSound(named: name)
        sound?.volume = soundVolume
        sound?.play()
    }

    private static func findMatchingMacro(
        for transcript: String,
        in macros: [PrecomputedMacro]
    ) -> VoiceMacro? {
        let normalizedTranscript = normalize(transcript)
        guard !normalizedTranscript.isEmpty else { return nil }

        return macros.first {
            normalizedTranscript == $0.normalizedCommand
        }?.original
    }

    static func aiProcessingFailureReason(
        for error: Error,
        fallback: String
    ) -> String {
        if case .requestTimedOut = error as? PostProcessingError {
            return "request-timed-out"
        }
        return fallback
    }

    private enum TranscriptProcessingOutcome {
        case skippedEmptyRawTranscript
        case voiceMacro(command: String)
        case postProcessingDisabled
        /// The person stopped the cleanup step (#699).
        case postProcessingStopped
        case postProcessingSucceeded
        case postProcessingSkippedCooldown
        case postProcessingRawFallback(reason: AIValidationFailure)
        case postProcessingFailedFallback
        case commandModeSucceeded(invocation: CommandInvocation)
        case commandModeSkippedCooldown(invocation: CommandInvocation)
        case commandModeFailedFallback(invocation: CommandInvocation)

        func statusMessage(isRetry: Bool = false) -> String {
            switch self {
            case .skippedEmptyRawTranscript:
                return "Skipped macros and post-processing for empty raw transcript"
            case .voiceMacro(let command):
                return "Voice macro used: \(command)"
            case .postProcessingDisabled:
                return "Post-processing disabled"
            case .postProcessingStopped:
                return "Post-processing stopped"
            case .postProcessingSucceeded:
                return isRetry ? "Post-processing succeeded (retried)" : "Post-processing succeeded"
            case .postProcessingSkippedCooldown:
                return "Post-processing skipped while configured models cool down"
            case .postProcessingRawFallback:
                return localizedCatalogString("Post-processing was not applied; the original transcript was kept.")
            case .postProcessingFailedFallback:
                return isRetry
                    ? "Post-processing failed on retry, using raw transcript"
                    : "Post-processing failed, using raw transcript"
            case .commandModeSucceeded(let invocation):
                return "Edit mode succeeded (\(invocation.rawValue))"
            case .commandModeSkippedCooldown(let invocation):
                return "Edit mode skipped while configured models cool down (\(invocation.rawValue))"
            case .commandModeFailedFallback(let invocation):
                return "Edit mode failed, using selected text (\(invocation.rawValue))"
            }
        }
    }

    private static func processTranscript(
        _ rawTranscript: String,
        intent: SessionIntent,
        context: AppContext,
        postProcessingService: PostProcessingService,
        precomputedMacros: [PrecomputedMacro],
        customVocabulary: String,
        customSystemPrompt: String,
        outputLanguage: String,
        spokenLanguage: SpokenLanguageResolution,
        postProcessingEnabled: Bool,
        stopSwitch: PostProcessingStopSwitch? = nil
    ) async -> (
        finalTranscript: String,
        outcome: TranscriptProcessingOutcome,
        prompt: String,
        userIssueRecord: QuillUserIssueRecord?,
        aiProcessingOutcome: AIProcessingOutcome
    ) {
        let trimmedRawTranscript = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedRawTranscript.isEmpty else {
            return ("", .skippedEmptyRawTranscript, "", nil, .failed(reason: "empty-raw-transcript"))
        }

        if case .command(let invocation, let selectedText) = intent {
            do {
                let result = try await postProcessingService.commandTransform(
                    selectedText: selectedText,
                    voiceCommand: rawTranscript,
                    context: context,
                    customVocabulary: customVocabulary,
                    outputLanguage: outputLanguage
                )
                let outcome: TranscriptProcessingOutcome = result.skippedDueToCooldown
                    ? .commandModeSkippedCooldown(invocation: invocation)
                    : .commandModeSucceeded(invocation: invocation)
                return (result.transcript, outcome, result.prompt, nil, .succeeded)
            } catch {
                let issue = postProcessingService.userIssue(
                    for: error,
                    operation: .commandTransform
                )
                os_log(
                    .error,
                    log: recordingLog,
                    "Edit mode failed: %{private}@",
                    issue.privateDiagnostic
                )
                return (
                    selectedText,
                    .commandModeFailedFallback(invocation: invocation),
                    "",
                    issue.record,
                    .failed(
                        reason: Self.aiProcessingFailureReason(
                            for: error,
                            fallback: "command-transform-failed"
                        )
                    )
                )
            }
        }

        if let macro = findMatchingMacro(
            for: trimmedRawTranscript,
            in: precomputedMacros
        ) {
            os_log(.info, log: recordingLog, "Voice macro triggered: %{public}@", macro.command)
            return (macro.payload, .voiceMacro(command: macro.command), "", nil, .succeeded)
        }

        if !postProcessingEnabled {
            return (rawTranscript, .postProcessingDisabled, "", nil, .succeeded)
        }

        do {
            let cleanup = { @Sendable in
                try await postProcessingService.postProcess(
                    transcript: trimmedRawTranscript,
                    context: context,
                    customVocabulary: customVocabulary,
                    customSystemPrompt: customSystemPrompt,
                    outputLanguage: outputLanguage,
                    spokenLanguage: spokenLanguage,
                    progress: stopSwitch.map { stopSwitch in
                        { @Sendable completed, total in
                            stopSwitch.reportProgress(completed: completed, total: total)
                        }
                    }
                )
            }
            let stoppedResult: PostProcessingResult?
            if let stopSwitch {
                stoppedResult = try await stopSwitch.run(cleanup)
            } else {
                stoppedResult = try await cleanup()
            }
            // The person stopped the cleanup: keep the transcript as it is,
            // the same as post-processing off, with no warning (#699).
            guard let result = stoppedResult else {
                return (rawTranscript, .postProcessingStopped, "", nil, .succeeded)
            }
            let outcome: TranscriptProcessingOutcome = result.skippedDueToCooldown
                ? .postProcessingSkippedCooldown
                : .postProcessingSucceeded
            return (result.transcript, outcome, result.prompt, result.userIssueRecord, .succeeded)
        } catch {
            let issue = postProcessingService.userIssue(for: error)
            os_log(
                .error,
                log: recordingLog,
                "Post-processing failed: %{private}@",
                issue.privateDiagnostic
            )
            let aiOutcome = AIProcessingOutcome.afterPostProcessingFailure(error)
            let outcome: TranscriptProcessingOutcome = switch aiOutcome {
            case .rawFallback(let reason): .postProcessingRawFallback(reason: reason)
            case .failed: .postProcessingFailedFallback
            case .succeeded: .postProcessingFailedFallback
            }
            return (trimmedRawTranscript, outcome, "", issue.record, aiOutcome)
        }
    }

    private static let realtimeCommitTimeoutSeconds: TimeInterval = 10

    /// Race an async operation against a timeout. If the timeout wins, the
    /// operation is cancelled (so its own cancellation handler can clean up)
    /// and `RealtimeTranscriptionError.commitTimedOut` is thrown.
    static func raceRealtimeCommitAgainstTimeout(
        timeoutSeconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeoutSeconds))
                throw RealtimeTranscriptionError.commitTimedOut
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw RealtimeTranscriptionError.commitTimedOut
            }
            return result
        }
    }

    /// Await the realtime WebSocket's final transcript. If it errors out (or
    /// was never started) fall back to the file-based POST so the user still
    /// gets a transcript. Runs the realtime commit and file upload in that
    /// strict order to avoid paying for both when realtime succeeds.
    private static func resolveRawTranscript(
        realtimeService: RealtimeTranscriptionService?,
        fileService: TranscriptionService,
        fileURL: URL,
        requestedLanguageCode: String
    ) async throws -> TranscriptionResult {
        if let realtimeService {
            do {
                try Task.checkCancellation()
                let text = try await Self.raceRealtimeCommitAgainstTimeout(
                    timeoutSeconds: realtimeCommitTimeoutSeconds
                ) {
                    try await withTaskCancellationHandler {
                        try await realtimeService.commitAndAwaitFinal()
                    } onCancel: {
                        realtimeService.cancel()
                    }
                }
                return TranscriptionResult(
                    text: text,
                    spokenLanguage: SpokenLanguageResolver.resolve(
                        requestedLanguageCode: requestedLanguageCode,
                        engineLanguageCode: nil,
                        transcript: text
                    )
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                return try await fileService.transcribe(fileURL: fileURL)
            }
        }
        return try await fileService.transcribe(fileURL: fileURL)
    }

    private func resolveStoppedRecordingContext(
        sessionContext: AppContext?,
        inFlightContextTask: Task<AppContext?, Never>?,
        generation: UUID
    ) async -> AppContext {
        // Context turned off since the recording started: nothing captured
        // for it goes to cleanup or into the note (upstream #341). Checked
        // again after waiting, since the setting can change meanwhile.
        guard !disableContextCapture, generation == contextCaptureGeneration else {
            return fallbackContextAtStop()
        }
        let resolvedContext: AppContext
        if let sessionContext {
            resolvedContext = sessionContext
        } else if let inFlightContext = await inFlightContextTask?.value {
            resolvedContext = inFlightContext
        } else {
            resolvedContext = fallbackContextAtStop()
        }
        guard !disableContextCapture, generation == contextCaptureGeneration else {
            return fallbackContextAtStop()
        }
        return Self.sanitizedCapturedContext(
            resolvedContext,
            contextCaptureDisabled: disableContextCapture
        )
    }

    @MainActor
    private func bootstrapLastTranscriptForPasteAgain(_ transcript: String, pressEnterCommandEnabled: Bool) {
        let parsedTranscript = Self.parseTranscriptCommands(
            from: transcript,
            pressEnterCommandEnabled: pressEnterCommandEnabled
        )
        let bootstrapTranscript = parsedTranscript.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bootstrapTranscript.isEmpty else { return }
        lastTranscript = bootstrapTranscript
    }

    private func makeStoppedTranscriptionCompletionSummary(
        transcription: TranscriptionResult,
        intent: SessionIntent,
        context: AppContext,
        postProcessingService: PostProcessingService,
        customVocabulary: String,
        customSystemPrompt: String,
        outputLanguage: String,
        postProcessingEnabled: Bool,
        pressEnterCommandEnabled: Bool,
        stopSwitch: PostProcessingStopSwitch? = nil
    ) async throws -> StoppedTranscriptionCompletionSummary {
        let parsedTranscript = Self.parseTranscriptCommands(
            from: transcription.text,
            pressEnterCommandEnabled: pressEnterCommandEnabled
        )
        try Task.checkCancellation()
        await MainActor.run { [weak self] in
            self?.debugStatusMessage = "Running post-processing"
        }
        let result = await Self.processTranscript(
            parsedTranscript.transcript,
            intent: intent,
            context: context,
            postProcessingService: postProcessingService,
            precomputedMacros: precomputedMacros,
            customVocabulary: customVocabulary,
            customSystemPrompt: customSystemPrompt,
            outputLanguage: outputLanguage,
            spokenLanguage: transcription.spokenLanguage,
            postProcessingEnabled: postProcessingEnabled,
            stopSwitch: stopSwitch
        )
        try Task.checkCancellation()
        let processingStatus = result.userIssueRecord?.persistedStatus
            ?? context.userIssueRecord?.persistedStatus
            ?? Self.statusMessage(
                for: result.outcome,
                parsedTranscript: parsedTranscript
            )
        return StoppedTranscriptionCompletionSummary(
            rawTranscript: parsedTranscript.transcript,
            finalTranscript: result.finalTranscript,
            prompt: result.prompt,
            processingStatus: processingStatus,
            shouldPressEnterAfterPaste: parsedTranscript.shouldPressEnterAfterPaste,
            spokenLanguage: transcription.spokenLanguage,
            aiProcessingOutcome: result.aiProcessingOutcome,
            postProcessingStopped: Self.wasPostProcessingStopped(result.outcome)
        )
    }

    private func runSuccessfulStoppedTranscriptionCompletionPipeline(
        jobID: UUID,
        overlayID: UUID,
        completion: StoppedTranscriptionCompletionSummary,
        context: AppContext,
        intent: SessionIntent,
        audioFileName: String?,
        settings: StoppedTranscriptionSettingsSnapshot
    ) async throws {
        try Task.checkCancellation()
        let calendarMatch = await calendarMatchForHistoryItem(jobID: jobID)
        try Task.checkCancellation()
        try await MainActor.run {
            try Task.checkCancellation()
            let historyID = activeTranscriptionJobs[jobID]?.liveNoteID
                ?? jobID
            let cloudContext = activeCloudTranscriptionContext(
                historyID: historyID,
                usesJobStore: settings.usesJobStore
            )
            guard isCurrentCloudTranscriptionExecution(
                historyID: historyID,
                context: cloudContext,
                requiresCloudExecution: settings.usesJobStore
            ) else {
                finishTranscriptionJob(jobID, overlayID: overlayID)
                return
            }
            let historySaved = recordPipelineHistoryEntry(
                jobID: jobID,
                rawTranscript: completion.rawTranscript,
                postProcessedTranscript: completion.finalTranscript,
                postProcessingPrompt: completion.prompt,
                systemPrompt: Self.resolvedSystemPrompt(settings.customSystemPrompt),
                context: context,
                processingStatus: completion.processingStatus,
                intent: intent,
                audioFileName: audioFileName,
                useLocalTranscriptionOverride: settings.useLocalTranscription,
                localTranscriptionModelIDOverride: settings.historyLocalTranscriptionModelID,
                usedContextCaptureOverride: settings.usedContextCapture,
                usedPostProcessingOverride: settings.usedPostProcessing
                    && !completion.postProcessingStopped,
                transcriptionLanguageCodeOverride: settings.transcriptionLanguage.code,
                spokenLanguage: completion.spokenLanguage,
                customVocabularyOverride: settings.customVocabulary,
                customSystemPromptOverride: settings.customSystemPrompt,
                calendarMatch: calendarMatch,
                aiProcessingOutcome: completion.aiProcessingOutcome,
                transcriptionFinished: true
            )
            completeCloudTranscriptionHistory(
                historyID: historyID,
                context: cloudContext,
                historySaved: historySaved
            )
            if let journalRecordingID = audioFileName.flatMap(
                recordingJournalID(forAudioFileName:)
            ) {
                discardRecordingJournalAfterSuccessfulTranscription(
                    recordingID: journalRecordingID
                )
            }
            cleanupActiveAudioRecordersIfIdle()
            let deliversToCursor = !inAppRecordingJobIDs.contains(jobID)
            let completionStatusText = !deliversToCursor
                ? "Done"
                : disableAutoPaste || !preserveClipboard ? "Copied to clipboard!" : "Pasted at cursor!"
            updateForegroundUIForStoppedTranscriptionCompletion(
                overlayID: overlayID,
                completion: completion,
                context: context,
                completionStatusText: completionStatusText,
                enterOnlyStatusText: "Pressed Enter",
                textInsertion: textInsertionPlans.removeValue(forKey: jobID),
                deliversToCursor: deliversToCursor
            )
            finishTranscriptionJob(jobID, overlayID: overlayID)
        }
    }

    @MainActor
    private func updateForegroundUIForStoppedTranscriptionCompletion(
        overlayID: UUID,
        completion: StoppedTranscriptionCompletionSummary,
        context: AppContext,
        completionStatusText: String,
        enterOnlyStatusText: String,
        textInsertion: TextInsertionPlan? = nil,
        deliversToCursor: Bool = true
    ) {
        guard overlayTranscriptionID == overlayID else { return }
        lastTranscript = completion.finalTranscript
        debugStatusMessage = "Done"
        statusText = completionStatusText
        if completion.finalTranscript.isEmpty {
            mcpLastRecordingFailed = true
            let pressesEnter = completion.shouldPressEnterAfterPaste && deliversToCursor
            statusText = pressesEnter ? enterOnlyStatusText : "Nothing to transcribe"
            dismissTranscribingOverlay()
            if pressesEnter {
                if let textInsertion {
                    if let target = textInsertion.target {
                        pressEnterWhenShortcutReleased(target: target)
                    } else {
                        showInsertionStatus("Original field unavailable — Enter skipped")
                    }
                } else {
                    pressEnterWhenShortcutReleased()
                }
            }
        } else {
            // Pasted text ends as done, even when AI cleanup fell back to the
            // raw transcript (#550). Fixed confirmation only; never the
            // transcript itself.
            dismissTranscribingOverlay()
            OverlayAccessibilityAnnouncer.announce(.done)
            // A recording started inside the app ends in its note: no paste
            // and no clipboard write (#557).
            guard deliversToCursor else {
                scheduleReadyStatusReset(after: 3, matching: [completionStatusText, "Nothing to transcribe", enterOnlyStatusText])
                return
            }
            if let textInsertion, !disableAutoPaste {
                insertTranscriptWhenShortcutReleased(
                    completion.finalTranscript,
                    target: textInsertion.target,
                    shouldPressEnter: completion.shouldPressEnterAfterPaste
                )
                scheduleReadyStatusReset(after: 3, matching: [completionStatusText, "Nothing to transcribe", enterOnlyStatusText])
                return
            }
            let pendingClipboardRestore = writeTranscriptToPasteboard(completion.finalTranscript)
            if !disableAutoPaste {
                pasteAtCursorWhenShortcutReleased {
                    if completion.shouldPressEnterAfterPaste {
                        self.pressEnterAfterPaste {
                            self.restoreClipboardIfNeeded(pendingClipboardRestore)
                        }
                    } else {
                        self.restoreClipboardIfNeeded(pendingClipboardRestore)
                    }
                }
            }
        }
        scheduleReadyStatusReset(after: 3, matching: [completionStatusText, "Nothing to transcribe", enterOnlyStatusText])
    }

    @MainActor
    private func finishTranscriptionJob(_ id: UUID, overlayID: UUID) {
        finishTranscriptionJob(id)
        if overlayTranscriptionID == overlayID {
            cancelTranscribingIndicatorTask()
        }
    }

    @MainActor
    private func completeStoppedRecording(
        _ completion: StoppedRecordingCompletion,
        overlayID: UUID,
        updateOwnedUI: () -> Void
    ) {
        cleanupActiveAudioRecordersIfIdle()
        if overlayTranscriptionID == overlayID {
            updateOwnedUI()
        }

        switch completion {
        case .transcriptionJob(let jobID):
            finishTranscriptionJob(jobID, overlayID: overlayID)
        case .audioOnly(let recordingID):
            pendingAudioOnlyStopIDs.remove(recordingID)
            removeUnfinishedRecordingNote(id: recordingID)
            terminateIfReady()
        }
    }

    @MainActor
    private func stopAndTranscribe() {
        guard activeRecordingStorageFailureID == nil else { return }
        overlayManager.endDegradedCombinedCaptureNoticeSession()
        cancelPendingShortcutStart()
        cancelRecordingInitializationTimer()
        shortcutSessionController.reset()
        activeRecordingTriggerMode = nil
        let sessionIntent = currentSessionIntent
        currentSessionIntent = .dictation
        clearAudioRecorderCallbacks()
        audioLevelCancellable?.cancel()
        audioLevelCancellable = nil
        pauseRecordingInputHints()

        let sessionContext = capturedContext
        let inFlightContextTask = contextCaptureTask
        let contextGeneration = contextCaptureGeneration
        let jobID = currentRecordingLiveNoteID ?? activeRecordingID ?? UUID()
        if activeOriginalFieldInsertionEnabled {
            textInsertionPlans[jobID] = TextInsertionPlan(target: activeTextInsertionTarget)
        }
        if !activeRecordingStartSource.deliversTranscriptToCursor {
            inAppRecordingJobIDs.insert(jobID)
        }
        activeOriginalFieldInsertionEnabled = false
        activeTextInsertionTarget = nil
        let liveNoteID = currentRecordingLiveNoteID
        currentRecordingLiveNoteID = nil
        let shouldTranscribe = shouldTranscribeActiveRecording
        activeRecordingTranscriptionEnabled = nil
        let recordingCalendarSnapshot = activeRecordingCalendarSnapshot
        let recordingStartedAt = activeRecordingStartedAt
        let recordingEndedAt = Date()
        activeRecordingStartedAt = nil
        activeRecordingCalendarSnapshot = nil

        if !shouldTranscribe {
            let audioOnlyOverlayID = overlayTranscriptionID
            capturedContext = nil
            contextCaptureTask?.cancel()
            contextCaptureTask = nil
            liveTranscriber?.cancel()
            liveTranscriber = nil
            liveTranscriptionSession = nil
            setActiveRecorderPCMHandler(nil)
            stopAndSaveAudioOnly(
                recordingID: jobID,
                recordingStartedAt: recordingStartedAt,
                recordingEndedAt: recordingEndedAt,
                calendarSnapshot: recordingCalendarSnapshot,
                overlayID: audioOnlyOverlayID
            )
            return
        }

        let startedAt = recordingEndedAt
        registerTranscriptionJob(
            id: jobID,
            startedAt: startedAt,
            sessionIntent: sessionIntent,
            sessionContext: sessionContext,
            contextTask: inFlightContextTask,
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt,
            isImportedAudio: false,
            calendarSnapshot: recordingCalendarSnapshot
        )
        updateTranscriptionJob(jobID) {
            $0.liveNoteID = liveNoteID
            $0.usesPostProcessing = activeRecordingUsesPostProcessing
        }
        capturedContext = nil
        contextCaptureTask = nil
        let myOverlayID = UUID()
        overlayTranscriptionID = myOverlayID
        isRecording = false
        restoreAudioInterruptionIfNeeded()
        refreshTranscribingState()
        statusText = localizedCatalogString("Preparing audio...")
        errorMessage = nil
        playAlertSound(named: "Pop")
        overlayManager.showTranscribing()

        let postProcessingService = makePostProcessingService()
        let capturedApiKey = resolvedTranscriptionAPIKey
        let capturedApiBaseURL = resolvedTranscriptionBaseURL
        let capturedUseLocalTranscription = useLocalTranscription
        let capturedLocalWhisperPath = localWhisperPath
        let capturedUseLegacyMlxWhisper = useLegacyMlxWhisper
        let capturedTranscriptionLanguage = transcriptionLanguage
        let capturedLocalTranscriptionModel = localTranscriptionModel
        let capturedTranscriptionModel = transcriptionModel
        let capturedNativeWhisperExecution = nativeWhisperExecutionSnapshot(
            useLocalTranscription: capturedUseLocalTranscription,
            localTranscriptionModel: capturedLocalTranscriptionModel,
            useLegacyMlxWhisper: capturedUseLegacyMlxWhisper
        )
        let capturedLocalAIExecution = capturedUseLocalTranscription
            ? localAITranscriptionExecutionSnapshot(
                for: currentNoteBrowserTranscriptionChoice
            )
            : nil
        let capturedUsesJobStore = Self.usesTranscriptionJobStore(
            useLocalTranscription: capturedUseLocalTranscription,
            localAIExecution: capturedLocalAIExecution
        )
        let capturedCustomVocabulary = customVocabulary
        let capturedCustomSystemPrompt = customSystemPrompt
        let capturedOutputLanguage = outputLanguage
        let capturedSettings = StoppedTranscriptionSettingsSnapshot(
            customVocabulary: capturedCustomVocabulary,
            customSystemPrompt: capturedCustomSystemPrompt,
            useLocalTranscription: capturedUseLocalTranscription,
            usesJobStore: capturedUsesJobStore,
            historyLocalTranscriptionModelID: capturedLocalAIExecution?.modelID
                ?? capturedLocalTranscriptionModel.id,
            localTranscriptionModel: capturedLocalTranscriptionModel,
            transcriptionLanguage: capturedTranscriptionLanguage,
            usedContextCapture: !disableContextCapture,
            usedPostProcessing: activeRecordingUsesPostProcessing
        )
        activeRecordingPostProcessingOverride = nil
        let capturedLiveTranscriber = liveTranscriber
        let capturedLiveTranscriptionSession = liveTranscriptionSession
        let capturedPressEnterCommandEnabled = isPressEnterVoiceCommandEnabled
        let capturedNoteAssetStore = noteAssetStore
        liveTranscriber = nil
        liveTranscriptionSession = nil
        setActiveRecorderPCMHandler(nil)

        if let transcriber = capturedLiveTranscriber, transcriber.handlesRecording {
            if overlayTranscriptionID == myOverlayID {
                prepareTranscribingOverlay(for: myOverlayID, statusText: localizedCatalogString("Transcribing..."), debugStatus: "Transcribing audio")
            }
            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    let rawTranscript = try await transcriber.finalize()
                    let transcription = TranscriptionResult(
                        text: rawTranscript,
                        spokenLanguage: SpokenLanguageResolver.resolve(
                            requestedLanguageCode: capturedSettings.transcriptionLanguage.code,
                            engineLanguageCode: nil,
                            transcript: rawTranscript
                        )
                    )
                    let savedAudioFile = transcriber.recordedAudioURL.flatMap { url -> SavedAudioFile? in
                        let saved = try? capturedNoteAssetStore.saveAudio(from: url)
                        try? FileManager.default.removeItem(at: url)
                        return saved
                    }
                    await MainActor.run {
                        self.updateTranscriptionJob(jobID) { $0.audioFileName = savedAudioFile?.fileName }
                    }
                    try Task.checkCancellation()
                    let stopSwitch = await MainActor.run { () -> PostProcessingStopSwitch? in
                        self.bootstrapLastTranscriptForPasteAgain(rawTranscript, pressEnterCommandEnabled: capturedPressEnterCommandEnabled)
                        return capturedSettings.usedPostProcessing
                            ? self.markTranscriptionJobPostProcessing(jobID, intent: sessionIntent)
                            : nil
                    }
                    let appContext = await self.resolveStoppedRecordingContext(
                        sessionContext: sessionContext,
                        inFlightContextTask: inFlightContextTask,
                        generation: contextGeneration
                    )
                    let completion = try await self.makeStoppedTranscriptionCompletionSummary(
                        transcription: transcription,
                        intent: sessionIntent,
                        context: appContext,
                        postProcessingService: postProcessingService,
                        customVocabulary: capturedCustomVocabulary,
                        customSystemPrompt: capturedCustomSystemPrompt,
                        outputLanguage: capturedOutputLanguage,
                        postProcessingEnabled: capturedSettings.usedPostProcessing,
                        pressEnterCommandEnabled: capturedPressEnterCommandEnabled,
                        stopSwitch: stopSwitch
                    )
                    try await self.runSuccessfulStoppedTranscriptionCompletionPipeline(
                        jobID: jobID,
                        overlayID: myOverlayID,
                        completion: completion,
                        context: appContext,
                        intent: sessionIntent,
                        audioFileName: savedAudioFile?.fileName,
                        settings: capturedSettings
                    )
                } catch is CancellationError {
                    await MainActor.run {
                        self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                    }
                } catch {
                    let issue = self.userIssue(
                        for: error,
                        fallbackCode: .localTranscriptionFailed,
                        localBackend: "Apple Speech",
                        modelID: capturedSettings.localTranscriptionModel.id
                    )
                    let resolvedContext = await self.resolveStoppedRecordingContext(
                        sessionContext: sessionContext,
                        inFlightContextTask: inFlightContextTask,
                        generation: contextGeneration
                    )
                    let errorAudioFile = transcriber.recordedAudioURL.flatMap { url -> SavedAudioFile? in
                        let saved = try? capturedNoteAssetStore.saveAudio(from: url)
                        try? FileManager.default.removeItem(at: url)
                        return saved
                    }
                    let calendarMatch = await self.calendarMatchForHistoryItem(jobID: jobID)
                    await MainActor.run {
                        self.updateTranscriptionJob(jobID) { $0.audioFileName = errorAudioFile?.fileName }
                        self.recordPipelineHistoryEntry(
                            jobID: jobID,
                            rawTranscript: "",
                            postProcessedTranscript: "",
                            postProcessingPrompt: "",
                            systemPrompt: Self.resolvedSystemPrompt(capturedSettings.customSystemPrompt),
                            context: resolvedContext,
                            processingStatus: issue.persistedStatus,
                            intent: sessionIntent,
                            audioFileName: errorAudioFile?.fileName,
                            useLocalTranscriptionOverride: capturedSettings.useLocalTranscription,
                            localTranscriptionModelIDOverride: capturedSettings.historyLocalTranscriptionModelID,
                            usedContextCaptureOverride: capturedSettings.usedContextCapture,
                            usedPostProcessingOverride: capturedSettings.usedPostProcessing,
                            transcriptionLanguageCodeOverride: capturedSettings.transcriptionLanguage.code,
                            customVocabularyOverride: capturedSettings.customVocabulary,
                            customSystemPromptOverride: capturedSettings.customSystemPrompt,
                            calendarMatch: calendarMatch
                        )
                        self.cleanupActiveAudioRecordersIfIdle()
                        guard self.overlayTranscriptionID == myOverlayID else {
                            self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                            return
                        }
                        let compactMessage = issue.record.presentation().compactMessage
                        self.errorMessage = compactMessage
                        self.statusText = localizedCatalogString("Error")
                        self.overlayManager.showError(compactMessage)
                        self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                    }
                }
            }
            updateTranscriptionJob(jobID) { $0.task = task }
            return
        }

        stopActiveAudioRecorder { [weak self] stoppedRecording in
            guard let self else { return }
            let fileURL: URL
            let recoverableJournalID: UUID?
            switch stoppedRecording {
            case .transcribable(let transcribableURL, let journalID):
                fileURL = transcribableURL
                recoverableJournalID = journalID
            case .recoveredWithoutTranscription(let recovered):
                self.persistRecoveredRecordingWithoutTranscription(
                    recovered,
                    completion: .transcriptionJob(jobID),
                    overlayID: myOverlayID
                )
                return
            case .preservedForRecovery(_, let message):
                self.errorMessage = localizedCatalogString(
                    "Audio was preserved for recovery."
                ) + " " + message
                self.statusText = localizedCatalogString("Error")
                self.dismissTranscribingOverlay()
                self.tearDownRealtimeService()
                self.cleanupActiveAudioRecordersIfIdle()
                self.finishTranscriptionJob(jobID)
                return
            case .empty:
                if self.overlayTranscriptionID == myOverlayID {
                    self.errorMessage = localizedCatalogString("No audio recorded")
                    self.statusText = localizedCatalogString("Error")
                    self.dismissTranscribingOverlay()
                }
                self.mcpLastRecordingFailed = true
                self.tearDownRealtimeService()
                self.cleanupActiveAudioRecordersIfIdle()
                self.finishTranscriptionJob(jobID)
                return
            }

            let savedAudioFile = try? capturedNoteAssetStore
                .adoptOrSaveStoppedAudio(from: fileURL)
            let transcriptionFileURL = savedAudioFile?.fileURL ?? fileURL
            if let savedAudioFile {
                let recoveryContext = (!self.disableContextCapture && contextGeneration == self.contextCaptureGeneration ? sessionContext : nil) ?? self.fallbackContextAtStop()
                let activeJob = self.activeTranscriptionJobs[jobID]
                let didPersistRecoveryPlaceholder = self.createTranscriptionRecoveryPlaceholder(
                    jobID: jobID,
                    noteID: liveNoteID ?? jobID,
                    startedAt: startedAt,
                    sessionIntent: sessionIntent,
                    context: recoveryContext,
                    audioFileName: savedAudioFile.fileName,
                    useLocalTranscription: capturedUseLocalTranscription,
                    localTranscriptionModelID: capturedSettings.historyLocalTranscriptionModelID,
                    transcriptionLanguageCode: capturedTranscriptionLanguage.code,
                    usedPostProcessing: capturedSettings.usedPostProcessing,
                    recordingStartedAt: activeJob?.recordingStartedAt,
                    recordingEndedAt: activeJob?.recordingEndedAt,
                    postProcessingStatusOverride: capturedUseLocalTranscription
                        ? nil
                        : PipelineHistoryItem.cloudTranscribingStatus
                )
                if didPersistRecoveryPlaceholder,
                   let recoverableJournalID {
                    do {
                        try recordingJournalStore.removeInflightRecording(
                            recordingID: recoverableJournalID
                        )
                    } catch {
                        os_log(
                            .error,
                            log: recordingLog,
                            "failed to remove fallback recording journal: %{public}@",
                            error.localizedDescription
                        )
                    }
                }
            } else {
                self.updateTranscriptionJob(jobID) { $0.audioFileName = nil }
            }
            let cloudHistoryID = activeTranscriptionJobs[jobID]?.liveNoteID
                ?? jobID
            let cloudExecutionContext = self.prepareCloudTranscriptionJob(
                historyID: cloudHistoryID,
                usesJobStore: capturedUsesJobStore,
                reportsProgressFromStart: capturedLocalAIExecution != nil,
                completionPolicy: TranscriptionCompletionSnapshot(
                    postProcessingEnabled: capturedSettings.usedPostProcessing,
                    outputLanguage: capturedOutputLanguage,
                    pressEnterCommandEnabled: capturedPressEnterCommandEnabled
                )
            )
            let activeRealtime = self.realtimeService
            let activeRealtimeLanguageConfiguration = self.realtimeLanguageConfiguration
            self.realtimeService = nil
            self.realtimeLanguageConfiguration = nil
            self.setActiveRecorderPCMHandler(nil)

            if self.overlayTranscriptionID == myOverlayID {
                self.prepareTranscribingOverlay(for: myOverlayID, statusText: "Transcribing...", debugStatus: "Transcribing audio")
            }

            let task = Task { [weak self] in
                guard let self else { return }
                defer { activeRealtime?.cancel() }
                do {
                    let transcription: TranscriptionResult
                    let liveResult = try await Self.finalizeLiveTranscript(
                        current: capturedLiveTranscriber,
                        finishedSegments: capturedLiveTranscriptionSession?.finishedSegments ?? [],
                        isIncomplete: capturedLiveTranscriptionSession.map {
                            $0.isIncomplete || $0.isRestartPending
                        } ?? false
                    )
                    if let text = liveResult, !text.isEmpty {
                        transcription = TranscriptionResult(
                            text: text,
                            spokenLanguage: SpokenLanguageResolver.resolve(
                                requestedLanguageCode: capturedSettings.transcriptionLanguage.code,
                                engineLanguageCode: nil,
                                transcript: text
                            )
                        )
                    } else {
                        let transcriptionService = try TranscriptionService(
                            apiKey: capturedApiKey,
                            baseURL: capturedApiBaseURL,
                            useLocalTranscription: capturedUseLocalTranscription,
                            localWhisperPath: capturedLocalWhisperPath.isEmpty ? nil : capturedLocalWhisperPath,
                            useLegacyMlxWhisper: capturedUseLegacyMlxWhisper,
                            transcriptionLanguage: capturedTranscriptionLanguage,
                            localTranscriptionModel: capturedLocalTranscriptionModel,
                            transcriptionModel: capturedTranscriptionModel,
                            nativeWhisperExecution: capturedNativeWhisperExecution,
                            localAIExecution: capturedLocalAIExecution,
                            cloudExecutionContext: cloudExecutionContext
                        )
                        transcription = try await self.withNativeWhisperFirstTranscriptionProgress(
                            noteID: cloudHistoryID,
                            usesNativeWhisper: activeRealtime == nil && Self.usesNativeWhisper(
                                useLocalTranscription: capturedUseLocalTranscription,
                                localAIExecution: capturedLocalAIExecution,
                                nativeWhisperExecution: capturedNativeWhisperExecution
                            )
                        ) {
                            try await Self.resolveRawTranscript(
                                realtimeService: activeRealtime,
                                fileService: transcriptionService,
                                fileURL: transcriptionFileURL,
                                requestedLanguageCode: activeRealtimeLanguageConfiguration?.requestedLanguageCode
                                    ?? capturedSettings.transcriptionLanguage.code
                            )
                        }
                    }
                    try Task.checkCancellation()
                    let isCurrentCloudExecution = await MainActor.run {
                        self.isCurrentCloudTranscriptionExecution(
                            historyID: cloudHistoryID,
                            context: cloudExecutionContext,
                            requiresCloudExecution: capturedUsesJobStore
                        )
                    }
                    guard isCurrentCloudExecution else { return }
                    let rawTranscript = transcription.text
                    let stopSwitch = await MainActor.run { () -> PostProcessingStopSwitch? in
                        self.bootstrapLastTranscriptForPasteAgain(rawTranscript, pressEnterCommandEnabled: capturedPressEnterCommandEnabled)
                        return capturedSettings.usedPostProcessing
                            ? self.markTranscriptionJobPostProcessing(jobID, intent: sessionIntent)
                            : nil
                    }
                    let appContext = await self.resolveStoppedRecordingContext(
                        sessionContext: sessionContext,
                        inFlightContextTask: inFlightContextTask,
                        generation: contextGeneration
                    )
                    let completion = try await self.makeStoppedTranscriptionCompletionSummary(
                        transcription: transcription,
                        intent: sessionIntent,
                        context: appContext,
                        postProcessingService: postProcessingService,
                        customVocabulary: capturedCustomVocabulary,
                        customSystemPrompt: capturedCustomSystemPrompt,
                        outputLanguage: capturedOutputLanguage,
                        postProcessingEnabled: capturedSettings.usedPostProcessing,
                        pressEnterCommandEnabled: capturedPressEnterCommandEnabled,
                        stopSwitch: stopSwitch
                    )
                    try await self.runSuccessfulStoppedTranscriptionCompletionPipeline(
                        jobID: jobID,
                        overlayID: myOverlayID,
                        completion: completion,
                        context: appContext,
                        intent: sessionIntent,
                        audioFileName: savedAudioFile?.fileName,
                        settings: capturedSettings
                    )
                } catch is CancellationError {
                    await MainActor.run {
                        self.finishCloudTranscriptionJob(
                            historyID: cloudHistoryID,
                            context: cloudExecutionContext
                        )
                        self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                    }
                } catch {
                    let issue = self.userIssue(
                        for: error,
                        fallbackCode: capturedUseLocalTranscription
                            ? .localTranscriptionFailed
                            : .providerConfigurationInvalid,
                        modelID: capturedUseLocalTranscription
                            ? capturedLocalTranscriptionModel.id
                            : capturedTranscriptionModel
                    )
                    let resolvedContext = await self.resolveStoppedRecordingContext(
                        sessionContext: sessionContext,
                        inFlightContextTask: inFlightContextTask,
                        generation: contextGeneration
                    )
                    let calendarMatch = await self.calendarMatchForHistoryItem(jobID: jobID)
                    await MainActor.run {
                        // A cancelled run can fail on its way out; the
                        // person's cancel already decided the note (#699).
                        guard !Task.isCancelled,
                              self.isCurrentCloudTranscriptionExecution(
                                historyID: cloudHistoryID,
                                context: cloudExecutionContext,
                                requiresCloudExecution: capturedUsesJobStore
                              ) else {
                            self.finishTranscriptionJob(
                                jobID,
                                overlayID: myOverlayID
                            )
                            return
                        }
                        self.finishCloudTranscriptionJob(
                            historyID: cloudHistoryID,
                            context: cloudExecutionContext
                        )
                        self.recordPipelineHistoryEntry(
                            jobID: jobID,
                            rawTranscript: "",
                            postProcessedTranscript: "",
                            postProcessingPrompt: "",
                            systemPrompt: Self.resolvedSystemPrompt(capturedSettings.customSystemPrompt),
                            context: resolvedContext,
                            processingStatus: issue.persistedStatus,
                            intent: sessionIntent,
                            audioFileName: savedAudioFile?.fileName,
                            useLocalTranscriptionOverride: capturedSettings.useLocalTranscription,
                            localTranscriptionModelIDOverride: capturedSettings.historyLocalTranscriptionModelID,
                            usedContextCaptureOverride: capturedSettings.usedContextCapture,
                            usedPostProcessingOverride: capturedSettings.usedPostProcessing,
                            transcriptionLanguageCodeOverride: capturedSettings.transcriptionLanguage.code,
                            customVocabularyOverride: capturedSettings.customVocabulary,
                            customSystemPromptOverride: capturedSettings.customSystemPrompt,
                            calendarMatch: calendarMatch
                        )
                        self.cleanupActiveAudioRecordersIfIdle()
                        guard self.overlayTranscriptionID == myOverlayID else {
                            self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                            return
                        }
                        let compactMessage = issue.record.presentation().compactMessage
                        self.errorMessage = compactMessage
                        self.statusText = localizedCatalogString("Error")
                        self.overlayManager.showError(compactMessage)
                        self.finishTranscriptionJob(jobID, overlayID: myOverlayID)
                    }
                }
            }
            self.updateTranscriptionJob(jobID) { $0.task = task }
            self.installCloudTranscriptionTask(
                task,
                historyID: cloudHistoryID,
                context: cloudExecutionContext
            )
        }
    }

    @MainActor
    private func stopAndSaveAudioOnly(
        recordingID: UUID,
        recordingStartedAt: Date?,
        recordingEndedAt: Date,
        calendarSnapshot: RecordingCalendarSnapshot?,
        overlayID: UUID
    ) {
        pendingAudioOnlyStopIDs.insert(recordingID)
        isRecording = false
        restoreAudioInterruptionIfNeeded()
        refreshTranscribingState()
        errorMessage = nil
        tearDownRealtimeService()

        stopActiveAudioRecorder { [weak self] stoppedRecording in
            guard let self else { return }
            switch stoppedRecording {
            case .transcribable(let fileURL, _):
                guard let savedAudioFile = try? noteAssetStore
                    .adoptOrSaveStoppedAudio(from: fileURL) else {
                    self.completeStoppedRecording(
                        .audioOnly(recordingID),
                        overlayID: overlayID
                    ) {
                        self.errorMessage = localizedCatalogString("No audio recorded")
                        self.statusText = localizedCatalogString("Error")
                        self.dismissTranscribingOverlay()
                    }
                    return
                }

                Task { [weak self] in
                    guard let self else { return }
                    let calendarMatch = await self.calendarMatchForStoppedRecording(
                        recordingStartedAt: recordingStartedAt,
                        recordingEndedAt: recordingEndedAt,
                        calendarSnapshot: calendarSnapshot
                    )
                    await MainActor.run {
                        self.persistAudioOnlyRecording(
                            recordingID: recordingID,
                            recordingStartedAt: recordingStartedAt,
                            recordingEndedAt: recordingEndedAt,
                            calendarMatch: calendarMatch,
                            audioFileName: savedAudioFile.fileName,
                            overlayID: overlayID
                        )
                    }
                }

            case .recoveredWithoutTranscription(let recovered):
                self.persistRecoveredRecordingWithoutTranscription(
                    recovered,
                    completion: .audioOnly(recordingID),
                    overlayID: overlayID
                )

            case .preservedForRecovery(_, let message):
                self.completeStoppedRecording(
                    .audioOnly(recordingID),
                    overlayID: overlayID
                ) {
                    self.errorMessage = localizedCatalogString("Audio was preserved for recovery.") + " " + message
                    self.statusText = localizedCatalogString("Error")
                    self.dismissTranscribingOverlay()
                }

            case .empty:
                self.mcpLastRecordingFailed = true
                self.completeStoppedRecording(
                    .audioOnly(recordingID),
                    overlayID: overlayID
                ) {
                    self.errorMessage = localizedCatalogString("No audio recorded")
                    self.statusText = localizedCatalogString("Error")
                    self.dismissTranscribingOverlay()
                }
            }
        }
    }

    @MainActor
    private func scheduleCloudTranscriptionAutoResume(
        _ reconciliation: CloudTranscriptionReconciliation,
        cloudDependenciesFactory:
            @escaping @Sendable () -> CloudTranscriptionDependencies,
        postProcessingService: PostProcessingService,
        voiceMacros: [VoiceMacro]
    ) {
        let runtime: CloudTranscriptionExecutionSnapshot
        do {
            runtime = try CloudTranscriptionExecutionSnapshot(
                baseURL: resolvedTranscriptionBaseURL,
                apiKey: resolvedTranscriptionAPIKey,
                model: resolvedStandardTranscriptionModelID,
                language: transcriptionLanguage.whisperArgument,
                encodedUploadCeilingBytes: 20_000_000
            )
        } catch {
            return
        }

        // The reconciler leaves cloud jobs waiting when no API key is set, so
        // Local AI jobs can still resume without one.
        let resumeLocal = startupLocalAI(
            for: currentNoteBrowserTranscriptionChoice,
            language: transcriptionLanguage
        )
        var input = TranscriptionRetryStartupInput(
            reconciliation: reconciliation,
            runtime: runtime,
            history: pipelineHistory,
            audioDirectory: storageLayout.audioDirectory,
            cloudDependenciesFactory: cloudDependenciesFactory,
            makeProcessingBehavior: { item, completion in
                let intent = SessionIntent.fromPersisted(
                    intent: item.intent,
                    selectedText: item.selectedText
                )
                let context = AppContext(
                    appName: item.contextAppName,
                    bundleIdentifier: item.contextBundleIdentifier,
                    windowTitle: item.contextWindowTitle,
                    selectedText: item.capturedSelection,
                    currentActivity: item.contextSummary,
                    contextSystemPrompt: item.contextSystemPrompt,
                    contextPrompt: item.contextPrompt,
                    screenshotDataURL: item.contextScreenshotDataURL,
                    screenshotMimeType: item.contextScreenshotDataURL != nil
                        ? "image/jpeg"
                        : nil,
                    screenshotError: nil
                )
                let customVocabulary = item.customVocabulary
                let customSystemPrompt = item.customSystemPrompt
                return TranscriptionRetryProcessingBehavior { transcription in
                    await Self.processRetryTranscription(
                        transcription,
                        intent: intent,
                        context: context,
                        postProcessingService: postProcessingService,
                        voiceMacros: voiceMacros,
                        customVocabulary: customVocabulary,
                        customSystemPrompt: customSystemPrompt,
                        completion: completion,
                        trimsFinalTranscript: false
                    )
                }
            }
        )
        input.localAIExecution = resumeLocal?.execution
        input.localAIResumeIdentity = resumeLocal?.resumeIdentity
        // A job that saved a model picked for its note resumes on it with the
        // current provider and the note's stored language, as the retry that
        // saved it ran, never on the selected model (#784).
        input.pickedCloudRuntime = { modelID, languageCode in
            try? CloudTranscriptionExecutionSnapshot(
                baseURL: runtime.baseURL.absoluteString,
                apiKey: runtime.apiKey,
                model: modelID,
                language: TranscriptionLanguage.find(code: languageCode).whisperArgument,
                encodedUploadCeilingBytes: runtime.encodedUploadCeilingBytes
            )
        }
        input.pickedLocalAI = { [weak self] modelID, languageCode in
            self?.startupLocalAI(
                for: .localAI(modelID: modelID),
                language: TranscriptionLanguage.find(code: languageCode)
            )
        }
        transcriptionRetryWorkflow.resumeAtStartup(
            input: input,
            runtime: transcriptionRetryWorkflowRuntime()
        )
    }

    /// The Local AI setup a saved job resumes on at startup, or nil when
    /// `choice` isn't a Local AI model.
    @MainActor
    private func startupLocalAI(
        for choice: TranscriptionBackendChoice,
        language: TranscriptionLanguage
    ) -> TranscriptionRetryStartupLocalAI? {
        guard let local = localAITranscriptionExecutionSnapshot(for: choice) else {
            return nil
        }
        return TranscriptionRetryStartupLocalAI(
            execution: LocalTranscriptionExecutionSnapshot(
                model: localTranscriptionModel,
                localWhisperPath: nil,
                useLegacyMlxWhisper: false,
                language: language,
                localAIExecution: local
            ),
            resumeIdentity: local.resumeIdentity(language: language.whisperArgument)
        )
    }

    @MainActor
    private func installCloudTranscriptionTask(
        _ task: Task<Void, Never>,
        historyID: UUID,
        context: CloudTranscriptionExecutionContext?
    ) {
        guard let context else { return }
        cloudTranscriptionHistoryCoordinator.install(
            task: task,
            historyID: historyID,
            session: context.session
        )
    }

    @MainActor
    private func isCurrentCloudTranscriptionExecution(
        historyID: UUID,
        context: CloudTranscriptionExecutionContext?,
        requiresCloudExecution: Bool
    ) -> Bool {
        guard let context else { return !requiresCloudExecution }
        return cloudTranscriptionHistoryCoordinator.isActive(
            historyID: historyID,
            session: context.session
        )
    }

    /// `reportsProgressFromStart` (Local AI, which always chunks) shows the
    /// note's bar at 0% as soon as the job starts, before the engine's first
    /// report, so the bar doesn't appear only partway through (#697).
    @MainActor
    private func prepareCloudTranscriptionJob(
        historyID: UUID,
        usesJobStore: Bool,
        reportsProgressFromStart: Bool = false,
        completionPolicy: TranscriptionCompletionSnapshot,
        pickedModelID: String? = nil
    ) -> CloudTranscriptionExecutionContext? {
        guard usesJobStore else { return nil }
        let session = cloudTranscriptionJobStore.beginSession(
            historyID: historyID
        )
        cloudTranscriptionHistoryCoordinator.activate(
            historyID: historyID,
            session: session
        )
        if reportsProgressFromStart {
            updateCloudTranscriptionProgress(.preparing, historyID: historyID, session: session)
        }
        let checkpointStore = cloudTranscriptionJobStore.checkpointStore(
            session: session,
            completionPolicy: completionPolicy.cloudJobPolicy,
            pickedModelID: pickedModelID
        )
        return CloudTranscriptionExecutionContext(
            historyID: historyID,
            session: session,
            checkpointStore: checkpointStore,
            progress: { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.updateCloudTranscriptionProgress(
                        progress,
                        historyID: historyID,
                        session: session
                    )
                }
            }
        )
    }

    @MainActor
    private func activeCloudTranscriptionContext(
        historyID: UUID,
        usesJobStore: Bool
    ) -> CloudTranscriptionExecutionContext? {
        guard usesJobStore else { return nil }
        return cloudTranscriptionHistoryCoordinator.context(
            historyID: historyID,
            store: cloudTranscriptionJobStore
        )
    }

    @MainActor
    private func updateCloudTranscriptionProgress(
        _ progress: CloudTranscriptionProgress,
        historyID: UUID,
        session: CloudTranscriptionJobSession
    ) {
        let displayProgress: CloudTranscriptionDisplayProgress
        switch progress {
        case .preparing:
            // Counts already shown (a resumed job) stay until the plan reports.
            guard cloudTranscriptionProgressByHistoryID[historyID] == nil else { return }
            displayProgress = .preparing
        case .planned(let completed, let total):
            displayProgress = CloudTranscriptionDisplayProgress(
                completedChunkCount: completed,
                totalChunkCount: total,
                activeAttempt: nil
            )
        case .uploading(let index, let total, let attempt):
            displayProgress = CloudTranscriptionDisplayProgress(
                completedChunkCount: index,
                totalChunkCount: total,
                activeAttempt: attempt
            )
        case .completed(let total):
            displayProgress = CloudTranscriptionDisplayProgress(
                completedChunkCount: total,
                totalChunkCount: total,
                activeAttempt: nil
            )
        }
        guard cloudTranscriptionHistoryCoordinator.updateProgress(
            displayProgress,
            historyID: historyID,
            session: session
        ) else {
            return
        }
        cloudTranscriptionProgressByHistoryID[historyID] = displayProgress
        noteFirstTranscriptionProgressed(noteID: historyID, progress: displayProgress)
    }

    @MainActor
    private func completeCloudTranscriptionHistory(
        historyID: UUID,
        context: CloudTranscriptionExecutionContext?,
        historySaved: Bool
    ) {
        guard let context,
              isCurrentCloudTranscriptionExecution(
                historyID: historyID,
                context: context,
                requiresCloudExecution: true
              ) else {
            return
        }
        defer {
            finishCloudTranscriptionJob(
                historyID: historyID,
                context: context
            )
        }
        guard historySaved,
              (try? cloudTranscriptionJobStore.load(historyID: historyID)) != nil else {
            return
        }
        do {
            try cloudTranscriptionJobStore.deleteCompletedJob(
                historyID: historyID,
                session: context.session
            )
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(
                prefix: localizedCatalogString(
                    "Unable to finish cloud transcription"
                ),
                providerDetail: error.localizedDescription
            )
        }
    }

    @MainActor
    private func finishCloudTranscriptionJob(
        historyID: UUID,
        context: CloudTranscriptionExecutionContext?
    ) {
        guard let context,
              isCurrentCloudTranscriptionExecution(
                historyID: historyID,
                context: context,
                requiresCloudExecution: true
              ) else {
            return
        }
        cloudTranscriptionHistoryCoordinator.finish(
            historyID: historyID,
            session: context.session
        )
        cloudTranscriptionJobStore.invalidateSession(historyID: historyID)
        cloudTranscriptionProgressByHistoryID.removeValue(forKey: historyID)
        if retryingItemIDs.contains(historyID) {
            // The retry ends as every retry does, its cleanup with it (#889).
            let before = retryingItemIDs
            retryingItemIDs.remove(historyID)
            noteRetriesChanged(from: before, progressBefore: cloudTranscriptionProgressByHistoryID)
        } else if !activeTranscriptionJobs.values.contains(where: { Self.noteWorkKey(of: $0) == historyID }) {
            // A job for the note ends its work when it finishes.
            noteFirstTranscriptionEnded(noteID: historyID)
        }
    }

    // 라이브 전사 시작 시 Note Browser에 즉시 표시될 예비 노트 생성
    @discardableResult
    @MainActor
    private func createLiveNote(jobID: UUID, noteID: UUID) -> Bool {
        updateTranscriptionJob(jobID) { $0.liveNoteID = noteID }
        let job = activeTranscriptionJobs[jobID]
        let entry = PipelineHistoryItem(
            id: noteID,
            timestamp: Date(),
            recordingStartedAt: job?.recordingStartedAt ?? activeRecordingStartedAt ?? Date(),
            recordingEndedAt: job?.recordingEndedAt,
            calendarMatch: nil,
            rawTranscript: "",
            postProcessedTranscript: "",
            postProcessingPrompt: nil,
            contextSummary: "",
            contextPrompt: nil,
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "",
            postProcessingStatus: "live-recording",
            debugStatus: "",
            customVocabulary: "",
            customSystemPrompt: customSystemPrompt,
            usedLocalTranscription: true,
            usedContextCapture: false,
            usedPostProcessing: false,
            transcriptionLanguageCode: transcriptionLanguage.code
        )
        do {
            let removed = try pipelineHistoryStore.append(entry, maxCount: maxPipelineHistoryCount)
            for removedAssets in removed {
                cleanupDeletedPipelineHistoryAssets(removedAssets)
            }
            applyLoadedHistory(pipelineHistoryStore.loadAllHistory())
            return true
        } catch {
            updateTranscriptionJob(jobID) { $0.liveNoteID = nil }
            return false
        }
    }

    /// Batch backends and record-only have no live transcriber, so their note
    /// is created here once audio capture starts. The note uses the recording
    /// session ID, which the stop path, the transcription job, and journal
    /// recovery all share, so the same note carries through to the result.
    @MainActor
    private func createRecordingNoteIfNeeded(recordingSessionID: UUID) {
        guard isCurrentRecordingSession(recordingSessionID),
              currentRecordingLiveNoteID == nil else { return }
        if createLiveNote(jobID: recordingSessionID, noteID: recordingSessionID) {
            currentRecordingLiveNoteID = recordingSessionID
        }
    }

    /// Detaches the recording note from a recording that stopped without a
    /// normal stop, so the next recording starts its own note. An empty note
    /// is removed; the saved audio comes back through journal recovery.
    @MainActor
    private func discardCurrentRecordingNote() {
        guard let noteID = currentRecordingLiveNoteID else { return }
        currentRecordingLiveNoteID = nil
        removeUnfinishedRecordingNote(id: noteID)
    }

    /// Removes a recording note that never received a transcript or audio,
    /// such as one left by an empty recording or a failed save.
    @MainActor
    private func removeUnfinishedRecordingNote(id: UUID) {
        guard let item = pipelineHistory.first(where: { $0.id == id }),
              item.isUnfinishedRecordingNote else { return }
        pipelineHistory.removeAll { $0.id == id }
        if let deletedAssets = try? pipelineHistoryStore.delete(id: id) {
            cleanupDeletedPipelineHistoryAssets(deletedAssets)
        }
    }

    // 라이브 전사 partial 결과로 노트 텍스트 업데이트
    @MainActor
    private func updateLiveNoteTranscript(noteID: UUID, _ text: String) {
        guard let index = pipelineHistory.firstIndex(where: { $0.id == noteID }) else { return }
        let existing = pipelineHistory[index]
        let updated = PipelineHistoryItem(
            intent: existing.intent,
            selectedText: existing.selectedText,
            capturedSelection: existing.capturedSelection,
            id: existing.id,
            timestamp: existing.timestamp,
            recordingStartedAt: existing.recordingStartedAt,
            recordingEndedAt: existing.recordingEndedAt,
            calendarMatch: existing.calendarMatch,
            rawTranscript: existing.rawTranscript,
            postProcessedTranscript: text,
            postProcessingPrompt: existing.postProcessingPrompt,
            systemPrompt: existing.systemPrompt,
            contextSummary: existing.contextSummary,
            contextSystemPrompt: existing.contextSystemPrompt,
            contextPrompt: existing.contextPrompt,
            contextScreenshotDataURL: existing.contextScreenshotDataURL,
            contextScreenshotStatus: existing.contextScreenshotStatus,
            postProcessingStatus: "live-recording",
            debugStatus: existing.debugStatus,
            customVocabulary: existing.customVocabulary,
            customSystemPrompt: existing.customSystemPrompt,
            audioFileName: existing.audioFileName,
            usedLocalTranscription: existing.usedLocalTranscription,
            usedContextCapture: existing.usedContextCapture,
            usedPostProcessing: existing.usedPostProcessing,
            transcriptionLanguageCode: existing.transcriptionLanguageCode,
            spokenLanguageCode: existing.spokenLanguageCode,
            spokenLanguageResolution: existing.spokenLanguageResolution,
            meetingSummaryAttempt: existing.meetingSummaryAttempt,
            localTranscriptionModelID: existing.localTranscriptionModelID,
            transcriptFileName: existing.transcriptFileName,
            contextAppName: existing.contextAppName,
            contextBundleIdentifier: existing.contextBundleIdentifier,
            contextWindowTitle: existing.contextWindowTitle,
            customTitle: existing.customTitle,
            meetingSummaryJSON: existing.meetingSummaryJSON,
            deletedAt: existing.deletedAt,
            fieldClock: existing.fieldClock
        )
        // DB write 없이 메모리만 업데이트 — partial 결과는 최종 저장 시 반영됨
        pipelineHistory[index] = updated
    }

    static func resolvedSystemPrompt(_ customSystemPrompt: String) -> String {
        customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? PostProcessingService.defaultSystemPrompt
            : customSystemPrompt
    }

    @MainActor
    private func appendPipelineHistoryItem(_ item: PipelineHistoryItem) throws -> [DeletedPipelineHistoryAssets] {
        // The note created when recording started shares this ID. Replace it,
        // keeping a title typed while recording, instead of adding a second row.
        // It is still that note when it already shows live text (#840).
        if let recordingNote = pipelineHistory.first(where: { $0.id == item.id }),
           recordingNote.postProcessingStatus == NoteMachineStatus.liveRecordingStatus {
            let replacement = item.withCustomTitle(recordingNote.customTitle)
            let removedStoredFiles = try pipelineHistoryStore.upsert(
                replacement,
                maxCount: maxPipelineHistoryCount
            )
            for removedAssets in removedStoredFiles {
                cleanupDeletedPipelineHistoryAssets(removedAssets)
            }
            movePipelineHistoryItemToTop(replacement)
            return []
        }
        // The store saves over a note it already holds (#840); then show its one copy.
        let isHeld = (pipelineHistory + recentlyDeletedNotes).contains(where: { $0.id == item.id })
        let removedStoredFiles = try pipelineHistoryStore.append(item, maxCount: maxPipelineHistoryCount)
        guard !isHeld else {
            applyLoadedHistory(pipelineHistoryStore.loadAllHistory())
            return removedStoredFiles
        }
        insertPipelineHistoryItemInTimeOrder(item)
        if pipelineHistory.count > maxPipelineHistoryCount {
            pipelineHistory.removeLast(pipelineHistory.count - maxPipelineHistoryCount)
        }
        return removedStoredFiles
    }

    enum AudioOnlyPersistenceFailureCleanupDecision: Equatable {
        case preserve
        case deleteUnreferencedAudio
    }

    static func audioOnlyPersistenceFailureCleanupDecision(
        hasJournalOwner: Bool,
        historyIsAvailableAndDurable: Bool,
        historyIsReadable: Bool,
        recordingIDExistsInHistory: Bool
    ) -> AudioOnlyPersistenceFailureCleanupDecision {
        guard !hasJournalOwner,
              historyIsAvailableAndDurable,
              historyIsReadable,
              !recordingIDExistsInHistory else {
            return .preserve
        }
        return .deleteUnreferencedAudio
    }

    @MainActor
    private func persistAudioOnlyRecording(
        recordingID: UUID,
        recordingStartedAt: Date?,
        recordingEndedAt: Date,
        calendarMatch: CalendarEventMatch?,
        audioFileName: String,
        overlayID: UUID
    ) {
        let item = PipelineHistoryItem.audioOnly(
            id: recordingID,
            timestamp: recordingEndedAt,
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt,
            calendarMatch: calendarMatch,
            audioFileName: audioFileName,
            transcriptionLanguageCode: transcriptionLanguage.code,
            localTranscriptionModelID: localTranscriptionModel.id
        )
        let journalRecordingID = recordingJournalID(
            forAudioFileName: audioFileName
        )

        do {
            let removed = try appendPipelineHistoryItem(item)
            for assets in removed {
                cleanupDeletedPipelineHistoryAssets(assets)
            }
            if let journalRecordingID {
                completePromotedRecordingJournal(
                    recordingID: journalRecordingID
                )
            }
            mcpLastRecordingFailed = false
            completeStoppedRecording(
                .audioOnly(recordingID),
                overlayID: overlayID
            ) {
                self.statusText = localizedCatalogString("Recording saved")
                self.debugStatusMessage = "Recording saved"
                self.errorMessage = nil
                self.dismissTranscribingOverlay()
                self.scheduleReadyStatusReset(
                    after: 3,
                    matching: [localizedCatalogString("Recording saved")]
                )
            }
        } catch {
            let historyWasAvailableAndDurable =
                pipelineHistoryStore.availability == .ready
                && pipelineHistoryStore.durability == .durable
            let historyWasReadable = historyWasAvailableAndDurable
                && pipelineHistoryStore.verifyHistoryReadable()
            let history = historyWasReadable
                ? pipelineHistoryStore.loadAllHistory()
                : []
            let audioFileIsReferenced = history.contains {
                $0.audioFileName == audioFileName
            }
            let historyIsStillAvailableAndDurable =
                pipelineHistoryStore.availability == .ready
                && pipelineHistoryStore.durability == .durable
            let cleanupDecision = Self
                .audioOnlyPersistenceFailureCleanupDecision(
                    hasJournalOwner: journalRecordingID != nil,
                    historyIsAvailableAndDurable:
                        historyWasAvailableAndDurable
                        && historyIsStillAvailableAndDurable,
                    historyIsReadable: historyWasReadable,
                    recordingIDExistsInHistory: history.contains {
                        $0.id == recordingID && !$0.isUnfinishedRecordingNote
                    } || audioFileIsReferenced
                )
            if cleanupDecision == .deleteUnreferencedAudio {
                try? noteAssetStore.deleteAudio(
                    fileName: audioFileName
                )
            }
            let message = userIssue(for: error).record.presentation().compactMessage
            completeStoppedRecording(
                .audioOnly(recordingID),
                overlayID: overlayID
            ) {
                self.errorMessage = message
                self.statusText = localizedCatalogString("Error")
                self.dismissTranscribingOverlay()
            }
        }
    }

    /// Imported audio can carry an earlier recording time; keep the list
    /// newest first like the store.
    /// Shows the live rows in the note list and the deleted ones in Recently
    /// Deleted. The store keeps both, so asset protection sees every file.
    @MainActor
    private func applyLoadedHistory(_ rows: [PipelineHistoryItem]) {
        let split = RecentlyDeletedPolicy.partition(rows)
        pipelineHistory = split.live
        recentlyDeletedNotes = split.deleted
        applyNoticeState(pipelineHistoryStore.noticeState())
    }

    /// The notices saved with the notes, at launch and on every reload.
    private func applyNoticeState(_ notices: NoteNoticeState) {
        dismissedNoticesByNoteID = notices.dismissed
        if notices.unchanged != unchangedRetranscriptions { unchangedRetranscriptions = notices.unchanged }
        if notices.conditionalDismissals != noticeDismissalsByNoteID {
            noticeDismissalsByNoteID = notices.conditionalDismissals
        }
        if notices.unchangedSummaries != unchangedMeetingSummaries {
            unchangedMeetingSummaries = notices.unchangedSummaries
        }
    }

    @MainActor
    func restoreRecentlyDeletedNote(id: UUID) {
        guard requireAvailableHistoryForMutation(),
              recentlyDeletedNotes.contains(where: { $0.id == id }) else { return }
        do {
            let restored = try pipelineHistoryStore.setDeletedAt(nil, id: id)
            recentlyDeletedNotes.removeAll { $0.id == id }
            insertPipelineHistoryItemInTimeOrder(restored)
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to restore the deleted note"), providerDetail: error.localizedDescription)
        }
    }

    /// Every stored note, live and in Recently Deleted. Use it wherever the
    /// question is "does any note still use this?".
    var storedHistory: [PipelineHistoryItem] {
        pipelineHistory + recentlyDeletedNotes
    }

    // MARK: - iCloud note sync

    /// Creates the sync controller at launch. It stays off until the user
    /// turns it on in Settings.
    @MainActor
    func startNoteSync() {
        guard noteSyncController == nil else { return }
        let controller = dependencies.makeNoteSyncController(storageLayout)
        controller.onEngineStop = { [weak self] in
            self?.noteAudioDownloader.cancelAll()
        }
        // Optimize Storage needs sync: whenever sync turns off (by the user
        // or by an account change) it turns off too, so it isn't on, and
        // removing recordings, the moment sync is back. A choice left on
        // from before this rule, with sync already off, is cleared here.
        controller.onSyncDisabled = {
            UserDefaults.standard.set(false, forKey: NoteAudioOffload.isOnKey)
        }
        if !controller.isEnabled {
            UserDefaults.standard.set(false, forKey: NoteAudioOffload.isOnKey)
        }
        controller.onRemoteChange = { [weak self] change in
            guard let self else { return }
            for assets in change.purged { noteAudioDownloader.cancel(noteID: assets.historyID) }
            // Another Mac replaced or removed the file: the earlier one's
            // download stops.
            for id in noteAudioDownloader.downloadingNotes.intersection(change.changed) {
                noteAudioDownloader.cancel(noteID: id, unlessDownloading: pipelineHistoryStore.audioManifest(id: id))
            }
            applyRemoteNoteChange(change)
        }
        noteSyncController = controller
        // Attaching starts the engine when sync is on, and it fetches then.
        connectNoteSync(to: pipelineHistoryStore)
        Task { @MainActor in await controller.deleteLeftoverAudio() }
    }

    /// Stamps notes whose speaker labels were saved, so they sync. One that
    /// can't be now is tried again: the labels are already here, and nothing
    /// else would send them.
    @MainActor
    private func sendSpeakers(of ids: Set<UUID>) {
        var failed = Set<UUID>()
        for id in ids {
            do { try pipelineHistoryStore.speakersChanged(id: id) } catch PipelineHistoryStoreError.historyEntryNotFound {
                // Its deletion runs: nothing to send.
            } catch {
                failed.insert(id)
            }
        }
        guard !failed.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            self?.sendSpeakers(of: failed)
        }
    }

    private func connectNoteSync(to store: PipelineHistoryStore) {
        Self.onMain { [weak self] in
            guard let labels = self?.speakerLabels else { return }
            // Notes are fetched and applied on the main thread.
            store.speakers = (
                read: labels.syncedData,
                write: { id, data in try MainActor.assumeIsolated { try labels.receive(data, for: id) } })
            store.takeKeptSpeakers()
        }
        store.onChange = { [weak self] changes in
            Self.onMain {
                // A deleted note's audio stops downloading.
                for case .deleted(let id, _, _) in changes {
                    self?.noteAudioDownloader.cancel(noteID: id)
                    self?.speakerLabels.forget(id)
                }
                for case .saved(let id) in changes { self?.speakerLabels.noteSaved(id) }
                self?.noteSyncController?.handleLocalChanges(changes)
            }
        }
        Self.onMain { [weak self] in
            self?.noteSyncController?.attach(store: store)
        }
    }

    private static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }

    /// Shows notes that arrived from other Macs: reloads the list, writes
    /// their transcript files under the same names, and removes the files
    /// of notes deleted elsewhere.
    @MainActor
    private func applyRemoteNoteChange(_ change: NoteSyncRemoteChange) {
        guard !isHistoryRecoveryOperationInProgress, !isHistoryUnavailable else { return }
        applyLoadedHistory(pipelineHistoryStore.loadAllHistory())
        let changed = Set(change.changed)
        for item in storedHistory where changed.contains(item.id) {
            guard let fileName = item.transcriptFileName else { continue }
            let content = item.postProcessedTranscript.isEmpty ? item.rawTranscript : item.postProcessedTranscript
            try? noteAssetStore.writeTranscript(fileName: fileName, content: content)
        }
        for assets in change.purged {
            cleanupDeletedPipelineHistoryAssets(assets, survivingHistory: storedHistory)
        }
    }

    @MainActor
    func deleteRecentlyDeletedNoteNow(id: UUID) {
        deleteRecentlyDeletedNotesNow(ids: [id])
    }

    /// Delete Now for the notes the person was shown, one or all of them
    /// (Delete All, #579). The person asked for it, so it doesn't wait for
    /// the iCloud check an automatic purge makes. A note that arrived after
    /// the list was shown isn't in `ids`, so it stays.
    @MainActor
    func deleteRecentlyDeletedNotesNow(ids: [UUID]) {
        guard requireAvailableHistoryForMutation() else { return }
        removeRecentlyDeletedNotes(ids: ids)
    }

    private var recentlyDeletedPurgeTimer: Timer?

    /// Purges expired notes now and then every hour, since Quill often runs
    /// for weeks without relaunching.
    @MainActor
    func startRecentlyDeletedPurgeSchedule() {
        purgeExpiredRecentlyDeletedNotes()
        removeUnusedNoteAudio()
        recentlyDeletedPurgeTimer?.invalidate()
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.purgeExpiredRecentlyDeletedNotes()
                self?.removeUnusedNoteAudio()
            }
        }
        // Common modes keep it firing while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        recentlyDeletedPurgeTimer = timer
    }

    @MainActor
    func stopRecentlyDeletedPurgeSchedule() {
        recentlyDeletedPurgeTimer?.invalidate()
        recentlyDeletedPurgeTimer = nil
    }

    /// Removes expired notes for good. It runs from a timer and when
    /// Settings opens, so it waits silently while history is busy.
    @MainActor
    func purgeExpiredRecentlyDeletedNotes(now: Date = Date()) {
        synchronizeHistoryPersistenceState()
        guard HistoryWorkflowAdmission.mutation(state: historyWorkflow.state) == .accepted else { return }
        let expiredIDs = expiredRecentlyDeletedNoteIDs(now: now)
        // With sync running the purge's delete reaches every device, so
        // iCloud is asked first whether another one restored the note (#562).
        if let controller = noteSyncController, controller.purgeChecksICloud {
            guard !expiredIDs.isEmpty, recentlyDeletedPurgeCheck == nil else { return }
            recentlyDeletedPurgeCheck = Task { @MainActor [weak self] in
                let checks = await controller.checkRecentlyDeletedInICloud(Set(expiredIDs))
                guard let self else { return }
                self.recentlyDeletedPurgeCheck = nil
                // History may have become busy meanwhile, and the check merged
                // iCloud's copies: a note restored later elsewhere is live now.
                self.synchronizeHistoryPersistenceState()
                guard HistoryWorkflowAdmission.mutation(state: self.historyWorkflow.state) == .accepted else { return }
                let stillExpired = Set(self.expiredRecentlyDeletedNoteIDs(now: now))
                // A note whose copy couldn't be fetched, read or merged waits.
                let purgeable = expiredIDs.filter { id in
                    stillExpired.contains(id) && (checks[id] == .gone || checks[id] == .merged)
                }
                self.removeRecentlyDeletedNotes(ids: purgeable, reportsErrors: false)
            }
            return
        }
        removeRecentlyDeletedNotes(ids: expiredIDs, reportsErrors: false)
    }

    /// The iCloud check of a purge in progress; one runs at a time.
    private(set) var recentlyDeletedPurgeCheck: Task<Void, Never>?

    // MARK: - Optimize Storage (#836)

    /// The iCloud check of an Optimize Storage pass; one runs at a time.
    private(set) var noteAudioOffloadCheck: Task<Void, Never>?
    /// Notes a pass asked iCloud about that iCloud answered and didn't confirm, and when:
    /// left out of the passes for `NoteAudioOffloadPass.unconfirmedWait`. In
    /// memory only.
    private var noteAudioOffloadUnconfirmed: [UUID: Date] = [:]

    /// Notes whose audio player is on screen (the note window, or a run in
    /// Settings), counted per view. A player reads the file: its waveform
    /// and length load in the background, and it plays from it.
    private var noteAudioPlayerViews: [UUID: Int] = [:]
    /// Notes whose Save Files is saving, counted per save. The copy runs in
    /// the background and can outlive its sheet.
    private var noteAudioExports: [UUID: Int] = [:]

    @MainActor
    func noteAudioPlayerAppeared(_ id: UUID) {
        noteAudioPlayerViews[id, default: 0] += 1
    }

    @MainActor
    func noteAudioPlayerDisappeared(_ id: UUID) {
        guard let count = noteAudioPlayerViews[id] else { return }
        noteAudioPlayerViews[id] = count > 1 ? count - 1 : nil
    }

    @MainActor
    func noteAudioExportChanged(_ id: UUID, isRunning: Bool) {
        if isRunning {
            noteAudioExports[id, default: 0] += 1
        } else if let count = noteAudioExports[id] {
            noteAudioExports[id] = count > 1 ? count - 1 : nil
        }
    }

    /// Whether anything here uses, or may soon open, the note's recording:
    /// its recording or first transcription, Recover Again, a
    /// retranscription running or its result waiting to be compared, a
    /// cloud transcription running, stopped, or saved to resume, cleanup,
    /// a download, Save Files, or its player on screen.
    @MainActor
    func isNoteAudioBusy(_ id: UUID) -> Bool {
        if isRecordingInProgress(noteID: id) || recoveringRecordingIDs.contains(id) { return true }
        let retry = transcriptionRetryWorkflow.state
        if retryingItemIDs.contains(id) || retry.retryingNoteIDs.contains(id)
            || retry.candidateNoteIDs.contains(id) || transcriptionCandidates[id] != nil { return true }
        if stoppedCloudTranscriptionIDs.contains(id)
            || cloudTranscriptionHistoryCoordinator.activeSession(historyID: id) != nil { return true }
        if speakerLabels.isBusy(id) { return true }
        if postProcessingNoteIDs.contains(id) || noteAudioDownloader.downloadingNotes.contains(id) { return true }
        if noteAudioPlayerViews[id] != nil || noteAudioExports[id] != nil { return true }
        // A saved cloud job resumes from this file; one that can't be read
        // counts as saved.
        do {
            return try cloudTranscriptionJobStore.load(historyID: id) != nil
        } catch {
            return true
        }
    }

    /// Optimize Storage: removes from this Mac the recordings of notes not
    /// used here for a week, once iCloud confirms it holds every part. Only
    /// the file in `audio/` goes: nothing in the store changes, so nothing
    /// syncs, and the note shows the download bar. Anything uncertain keeps
    /// the file until the next pass, an hour later.
    @MainActor
    func removeUnusedNoteAudio(now: Date = Date()) {
        // Downloading every recording before deleting from iCloud: none is
        // removed meanwhile.
        guard !noteAudioDownloadThenDelete.isRunning, NoteAudioOffload.isOn,
              let controller = noteSyncController, controller.canConfirmAudioInICloud,
              noteAudioOffloadCheck == nil else { return }
        synchronizeHistoryPersistenceState()
        guard HistoryWorkflowAdmission.mutation(state: historyWorkflow.state) == .accepted else { return }
        let retention = NoteAudioOffload.retention
        // One entry per note even if the store held an ID twice (#840).
        var seenIDs = Set<UUID>()
        let candidates = noteAudioOffloadCandidates(now: now, retention: retention)
            .filter { seenIDs.insert($0.id).inserted }
        // A note iCloud didn't confirm waits, so it can't hold up the rest.
        let next = NoteAudioOffloadPass.notesToAsk(
            candidates: candidates.map { (id: $0.id, lastUsed: $0.lastUsed) },
            waiting: noteAudioOffloadUnconfirmed,
            now: now
        )
        noteAudioOffloadUnconfirmed = next.waiting
        let candidatesByID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        let asked = next.ask.compactMap { candidatesByID[$0] }
        guard !asked.isEmpty else { return }
        let filesAsked = Dictionary(uniqueKeysWithValues: asked.map { ($0.id, $0.file) })
        noteAudioOffloadCheck = Task { @MainActor [weak self] in
            let confirmed = await controller.confirmAudioInICloud(asked.map(\.id))
            guard let self else { return }
            self.noteAudioOffloadCheck = nil
            // Nil: iCloud couldn't be asked, which says nothing about these
            // notes, so none of them waits.
            guard let confirmed else { return }
            for candidate in asked {
                self.noteAudioOffloadUnconfirmed[candidate.id] = confirmed.contains(candidate.id) ? nil : now
            }
            // iCloud's answer holds only now: everything below runs without
            // waiting, from state read again.
            guard !confirmed.isEmpty, NoteAudioOffload.isOn, !self.noteAudioDownloadThenDelete.isRunning,
                  self.noteSyncController === controller, controller.canConfirmAudioInICloud else { return }
            self.synchronizeHistoryPersistenceState()
            guard HistoryWorkflowAdmission.mutation(state: self.historyWorkflow.state) == .accepted else { return }
            var removed = false
            for candidate in self.noteAudioOffloadCandidates(now: now, retention: retention)
            where confirmed.contains(candidate.id) && filesAsked[candidate.id] == candidate.file {
                // The candidates read the file and its marker again: the
                // file asked about, still the size the marker names.
                // A failed removal is tried again next pass.
                guard (try? FileManager.default.removeItem(at: candidate.url)) != nil else { continue }
                removed = true
            }
            // The note window reads the file's state when it redraws.
            if removed { self.objectWillChange.send() }
        }
    }

    private struct NoteAudioOffloadCandidate {
        let id: UUID
        let url: URL
        let file: NoteAudioOffloadPass.LocalFile
        let lastUsed: Date
    }

    /// The notes whose recording the policy lets this Mac remove now.
    @MainActor
    private func noteAudioOffloadCandidates(now: Date, retention: TimeInterval) -> [NoteAudioOffloadCandidate] {
        let isOn = NoteAudioOffload.isOn
        let isSyncRunning = noteSyncController?.canConfirmAudioInICloud == true
        // The policy rules out most notes from their dates and marker alone,
        // before their transcripts are read or their files looked at (#842).
        func passesPolicy(_ snapshot: NoteAudioOffloadSnapshot) -> Bool {
            NoteAudioOffloadPolicy.isCandidate(
                NoteAudioOffload.policyNote(snapshot, hasLocalAudio: true, isBusy: false),
                isOptimizeOn: isOn, isSyncRunning: isSyncRunning, now: now, retention: retention
            )
        }
        let snapshots = pipelineHistoryStore.audioOffloadSnapshots(mayBeCandidate: passesPolicy)
        var namedBy: [String: Int] = [:]
        var rowsByID: [UUID: Int] = [:]
        for snapshot in snapshots {
            if let name = snapshot.audioFileName { namedBy[NoteAudioOffloadPass.sameFileKey(name), default: 0] += 1 }
            rowsByID[snapshot.id, default: 0] += 1
        }
        return snapshots.compactMap { snapshot in
            // An id two rows share stays: which row iCloud's answer is for
            // isn't known.
            guard rowsByID[snapshot.id] == 1, passesPolicy(snapshot) else { return nil }
            // A file another note also names stays.
            guard let name = snapshot.audioFileName, namedBy[NoteAudioOffloadPass.sameFileKey(name)] == 1,
                  let url = noteAssetStore.storedAudioURL(fileName: name),
                  let file = NoteAudioOffloadPass.LocalFile(at: url),
                  // The file here must be the size its marker names.
                  let manifest = snapshot.manifest, file.matches(manifest),
                  // Launch recovery and Recover Again read and write this
                  // file while the recording's journal is here.
                  !FileManager.default.fileExists(
                      atPath: recordingJournalStore.recordingDirectory(recordingID: snapshot.id).path
                  ) else { return nil }
            // The busy check reads job files, so it runs last.
            var note = NoteAudioOffload.policyNote(snapshot, hasLocalAudio: true, isBusy: false)
            note.isBusy = isNoteAudioBusy(snapshot.id)
            guard NoteAudioOffloadPolicy.isCandidate(note, isOptimizeOn: isOn, isSyncRunning: isSyncRunning, now: now, retention: retention) else { return nil }
            return NoteAudioOffloadCandidate(id: snapshot.id, url: url, file: file, lastUsed: NoteAudioOffloadPolicy.lastUsed(note))
        }
    }

    private func expiredRecentlyDeletedNoteIDs(now: Date) -> [UUID] {
        recentlyDeletedNotes.compactMap { note -> UUID? in
            guard let deletedAt = note.deletedAt,
                  RecentlyDeletedPolicy.isExpired(deletedAt: deletedAt, now: now) else { return nil }
            return note.id
        }
    }

    /// Deletes Recently Deleted rows, then their files once, against one
    /// load of the surviving rows.
    @MainActor
    private func removeRecentlyDeletedNotes(ids: [UUID], reportsErrors: Bool = true) {
        let ids = ids.filter { id in recentlyDeletedNotes.contains { $0.id == id } }
        guard !ids.isEmpty else { return }
        var removedAssets: [DeletedPipelineHistoryAssets] = []
        var removedIDs: Set<UUID> = []
        var failure: Error?
        for id in ids {
            do {
                if let assets = try pipelineHistoryStore.delete(id: id, requiresDurableStore: true) {
                    removedAssets.append(assets)
                }
                removedIDs.insert(id)
                // The same teardown as moving a note here, for any state
                // that came back since.
                transcriptionRetryWorkflow.cancel(noteID: id)
                meetingSummaryWorkflow.forget(noteID: id)
                forgetMeetingSummarySourceFingerprints(noteID: id)
                forgetWarningBannerState(for: id)
            } catch {
                failure = failure ?? error
            }
        }
        // One list update for the whole batch.
        if !removedIDs.isEmpty {
            recentlyDeletedNotes.removeAll { removedIDs.contains($0.id) }
        }
        if !removedAssets.isEmpty {
            // Survivors come from the store, so files another row still uses
            // (live or deleted) are kept. Without trusted references, nothing
            // is removed.
            let trusted = pipelineHistoryStore.availability == .ready
                && pipelineHistoryStore.referenceTrust.permitsStartupReferenceCleanup
            let survivors = trusted ? pipelineHistoryStore.loadAllHistory() : nil
            for assets in removedAssets {
                cleanupDeletedPipelineHistoryAssets(assets, survivingHistory: survivors)
            }
        }
        if let failure {
            // The purge runs in the background; it never raises a banner.
            guard reportsErrors else {
                print("[RecentlyDeleted] Purge skipped notes it couldn't delete")
                return
            }
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to delete run history entry"), providerDetail: failure.localizedDescription)
        }
    }

    @MainActor
    private func insertPipelineHistoryItemInTimeOrder(_ item: PipelineHistoryItem) {
        let index = PipelineHistoryOrdering.insertionIndex(
            for: item.timestamp,
            in: pipelineHistory.map(\.timestamp)
        )
        pipelineHistory.insert(item, at: index)
    }

    /// Replaces a note and moves it to the top, where a newly saved note
    /// would appear, in one change. Removing and inserting separately
    /// publishes a list without the note, and the Note Browser then leaves
    /// it for another note (#549).
    @MainActor
    private func movePipelineHistoryItemToTop(_ item: PipelineHistoryItem) {
        pipelineHistory = [item] + pipelineHistory.filter { $0.id != item.id }
    }

    @MainActor
    private func updatePipelineHistoryItem(_ item: PipelineHistoryItem) {
        if let index = pipelineHistory.firstIndex(where: { $0.id == item.id }) {
            pipelineHistory[index] = item
        } else {
            pipelineHistory.insert(item, at: 0)
            if pipelineHistory.count > maxPipelineHistoryCount {
                pipelineHistory.removeLast(pipelineHistory.count - maxPipelineHistoryCount)
            }
        }
    }

    @MainActor
    private func persistRecoveredRecordingWithoutTranscription(
        _ recovered: RecoveredRecordingArtifact,
        completion: StoppedRecordingCompletion,
        overlayID: UUID
    ) {
        let presentation: (errorMessage: String, statusText: String)
        do {
            let removedAssets = try RecordingRecoveryHistory(
                journalStore: recordingJournalStore,
                historyStore: pipelineHistoryStore
            ).persist(recovered, maxCount: maxPipelineHistoryCount)
            for assets in removedAssets {
                cleanupDeletedPipelineHistoryAssets(assets)
            }
            if let item = pipelineHistoryStore.loadAllHistory().first(where: {
                $0.id == recovered.recordingID
            }) {
                let normalized = item.isIncompleteTranscription
                    ? item.markInterruptedBeforeCompletion()
                    : item
                if normalized.postProcessingStatus != item.postProcessingStatus {
                    try pipelineHistoryStore.update(normalized)
                }
            }
            applyLoadedHistory(Self.markInterruptedRecoveryPlaceholders(
                in: pipelineHistoryStore.loadAllHistory(),
                store: pipelineHistoryStore
            ))
            presentation = (
                localizedCatalogString(recovered.mode.descriptionLocalizationKey),
                localizedCatalogString(recovered.mode.titleLocalizationKey)
            )
        } catch {
            presentation = (
                LocalizedUserMessage.providerFailure(
                    prefix: localizedCatalogString("Unable to save recovery entry"),
                    providerDetail: error.localizedDescription
                ),
                localizedCatalogString("Error")
            )
        }
        tearDownRealtimeService()
        completeStoppedRecording(
            completion,
            overlayID: overlayID
        ) {
            self.errorMessage = presentation.errorMessage
            self.statusText = presentation.statusText
            self.dismissTranscribingOverlay()
        }
    }

    @MainActor
    private func createTranscriptionRecoveryPlaceholder(
        jobID: UUID,
        noteID: UUID,
        startedAt: Date,
        sessionIntent: SessionIntent,
        context: AppContext,
        audioFileName: String,
        useLocalTranscription: Bool,
        localTranscriptionModelID: String,
        transcriptionLanguageCode: String,
        usedPostProcessing: Bool,
        recordingStartedAt: Date?,
        recordingEndedAt: Date?,
        postProcessingStatusOverride: String? = nil
    ) -> Bool {
        let item = PipelineHistoryItem.transcriptionRecoveryPlaceholder(
            id: noteID,
            timestamp: startedAt,
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt,
            intent: sessionIntent.persistedIntent,
            selectedText: sessionIntent.persistedSelectedText,
            capturedSelection: context.selectedText,
            contextSummary: context.contextSummary,
            contextSystemPrompt: context.contextSystemPrompt,
            contextPrompt: context.contextPrompt,
            contextScreenshotDataURL: context.screenshotDataURL,
            contextScreenshotStatus: context.screenshotError ?? "available (\(context.screenshotMimeType ?? "image"))",
            systemPrompt: Self.resolvedSystemPrompt(customSystemPrompt),
            customVocabulary: customVocabulary,
            customSystemPrompt: customSystemPrompt,
            audioFileName: audioFileName,
            usedLocalTranscription: useLocalTranscription,
            usedContextCapture: !disableContextCapture,
            usedPostProcessing: usedPostProcessing,
            transcriptionLanguageCode: transcriptionLanguageCode,
            localTranscriptionModelID: localTranscriptionModelID,
            contextAppName: context.appName,
            contextBundleIdentifier: context.bundleIdentifier,
            contextWindowTitle: context.windowTitle,
            postProcessingStatusOverride: postProcessingStatusOverride
        ).withCustomTitle(
            pipelineHistory.first(where: { $0.id == noteID })?.customTitle
        )
        let replacesRecordingNote = pipelineHistory.contains {
            $0.id == noteID && $0.isUnfinishedRecordingNote
        }
        do {
            let removedStoredFiles = try pipelineHistoryStore.upsert(
                item,
                maxCount: maxPipelineHistoryCount,
                requiresDurableStore: true
            )
            for removedAssets in removedStoredFiles {
                cleanupDeletedPipelineHistoryAssets(removedAssets)
            }
            if replacesRecordingNote {
                movePipelineHistoryItemToTop(item)
            } else {
                updatePipelineHistoryItem(item)
            }
            updateTranscriptionJob(jobID) {
                $0.liveNoteID = noteID
                $0.audioFileName = audioFileName
            }
            return true
        } catch {
            errorMessage = LocalizedUserMessage.providerFailure(prefix: localizedCatalogString("Unable to save recovery entry"), providerDetail: error.localizedDescription)
            return false
        }
    }

    private func calendarMatchForStoppedRecording(
        recordingStartedAt: Date?,
        recordingEndedAt: Date,
        calendarSnapshot: RecordingCalendarSnapshot?
    ) async -> CalendarEventMatch? {
        if let match = Self.calendarMatch(from: calendarSnapshot) {
            return match
        }

        guard let recordingStartedAt else { return nil }
        return await calendarEventMatch(
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt
        )
    }

    /// The event a recording was started for, from a meeting reminder.
    /// Nil when there is no snapshot or it is missing a field.
    static func calendarMatch(from calendarSnapshot: RecordingCalendarSnapshot?) -> CalendarEventMatch? {
        guard let calendarSnapshot,
              let calendarID = calendarSnapshot.calendarID,
              let eventID = calendarSnapshot.eventID,
              let title = calendarSnapshot.title,
              let start = calendarSnapshot.startDate,
              let end = calendarSnapshot.endDate else {
            return nil
        }
        let matchSource = CalendarMatchSource(
            rawValue: calendarSnapshot.matchSource ?? ""
        ) ?? .calendarNotification
        let attendees = calendarSnapshot.attendeeNames.map {
            CalendarEventAttendee(
                displayName: $0,
                email: nil,
                responseStatus: nil,
                isOptional: false,
                isSelf: false
            )
        }
        let provider = calendarSnapshot.provider.flatMap(CalendarProvider.init(rawValue:))
        return CalendarEventMatch(
            accountID: provider == .apple ? Self.appleCalendarAccountID : nil,
            calendarID: calendarID,
            eventID: eventID,
            title: title,
            start: start,
            end: end,
            attendees: attendees,
            matchSource: matchSource,
            titleState: .applied,
            provider: provider
        )
    }

    private func calendarEventMatch(
        recordingStartedAt: Date,
        recordingEndedAt: Date
    ) async -> CalendarEventMatch? {
        guard recordingEndedAt > recordingStartedAt else { return nil }
        let appleIDs = await MainActor.run { readableAppleCalendarIDs }
        let google = await googleCalendarEventFetch(from: recordingStartedAt, to: recordingEndedAt, reportsHealth: true)
        let apple: [CalendarEvent]? = appleIDs.isEmpty
            ? nil
            : await MainActor.run { appleCalendarService.events(calendarIDs: appleIDs, from: recordingStartedAt, to: recordingEndedAt) }
        guard let events = try? CalendarEventCollection.combine(google: google, apple: apple).events,
              let event = CalendarEventMatcher.bestMatch(
                recordingStartedAt: recordingStartedAt,
                recordingEndedAt: recordingEndedAt,
                events: events
              ) else {
            return nil
        }
        return event.match(
            accountID: event.provider == .apple ? Self.appleCalendarAccountID : nil,
            source: .overlapSuggestion,
            titleState: .suggested
        )
    }

    /// Every Google account's events for an interval, one result per
    /// account with a selected calendar (#929).
    private func googleCalendarEventFetch(
        from start: Date,
        to end: Date,
        reportsHealth: Bool
    ) async -> [GoogleAccountEventsResult] {
        let accounts = await MainActor.run {
            googleCalendarAccounts.filter { !$0.selectedCalendarIDs.isEmpty }.map {
                ($0.id, $0.selectedCalendarIDs, googleAccountGenerations[$0.id, default: 0])
            }
        }
        var results: [GoogleAccountEventsResult] = []
        for (accountKey, selectedCalendarIDs, generation) in accounts {
            let fetch = await googleCalendarEventFetch(
                accountKey: accountKey,
                selectedCalendarIDs: selectedCalendarIDs,
                from: start,
                to: end,
                reportsHealth: reportsHealth
            )
            let needsReconnect: Bool
            if case .failure(let error) = fetch.result {
                needsReconnect = Self.isGoogleCalendarReconnectError(error)
            } else {
                needsReconnect = false
            }
            results.append(GoogleAccountEventsResult(
                accountKey: accountKey,
                selectedCalendarIDs: selectedCalendarIDs,
                result: fetch.result,
                failedCalendarIDs: fetch.failedCalendarIDs,
                needsReconnect: needsReconnect,
                generation: generation
            ))
        }
        return results
    }

    /// One account's events for an interval, and the selected calendars
    /// that could not be read while the others were.
    private func googleCalendarEventFetch(
        accountKey: String,
        selectedCalendarIDs: Set<String>,
        from start: Date,
        to end: Date,
        reportsHealth: Bool
    ) async -> (result: Result<[CalendarEvent], Error>, failedCalendarIDs: Set<String>) {
        // Status is reported only while the account is the one the read
        // started with (#929).
        let generation = await MainActor.run { googleAccountGenerations[accountKey, default: 0] }
        let reportsHealth = { @MainActor [unowned self] in
            reportsHealth && googleAccountGenerations[accountKey, default: 0] == generation
        }
        do {
            guard let token = try await validGoogleCalendarToken(accountKey: accountKey) else {
                await MainActor.run {
                    guard reportsHealth() else { return }
                    markGoogleCalendarNeedsReconnect(
                        accountKey: accountKey,
                        feature: .recordingMatch,
                        message: localizedCatalogString("Google Calendar needs reconnecting. Calendar-based note titles may be unavailable.")
                    )
                }
                return (.failure(GoogleCalendarHealthError.needsReconnect), [])
            }
            let fetchResult = await Self.googleCalendarServiceFactory()
                .fetchEventsWithDiagnostics(
                    accessToken: token.accessToken,
                    calendarIDs: Array(selectedCalendarIDs),
                    timeMin: start,
                    timeMax: end,
                    isOnline: Self.googleCalendarNetworkIsOnline
                )
            // Cut short by a newer request: not a complete list.
            if fetchResult.failure == .cancelled {
                return (.failure(CancellationError()), [])
            }
            await MainActor.run {
                guard reportsHealth() else { return }
                if let failure = fetchResult.failure {
                    recordGoogleCalendarFailure(
                        accountKey: accountKey,
                        failure,
                        feature: .recordingMatch,
                        message: localizedCatalogString("Some Google calendars could not be refreshed. Calendar-based note titles may be incomplete.")
                    )
                } else {
                    markGoogleCalendarHealthy(accountKey: accountKey, feature: .recordingMatch)
                }
            }
            return (.success(fetchResult.events), Set(fetchResult.failedCalendarIDs))
        } catch {
            await MainActor.run {
                guard reportsHealth() else { return }
                if Self.isGoogleCalendarReconnectError(error) {
                    markGoogleCalendarNeedsReconnect(
                        accountKey: accountKey,
                        feature: .recordingMatch,
                        message: localizedCatalogString("Google Calendar needs reconnecting. Calendar-based note titles may be unavailable.")
                    )
                } else {
                    recordGoogleCalendarFailure(
                        accountKey: accountKey,
                        error,
                        feature: .recordingMatch,
                        message: localizedCatalogFormat("Unable to refresh Google Calendar for note titles: %@", error.localizedDescription)
                    )
                }
            }
            return (.failure(error), [])
        }
    }

    struct CalendarDayEventsResult: Equatable {
        let events: [CalendarEvent]
        let googleFailed: Bool
        /// A connected source with at least one calendar Quill can read.
        let hasReadableSource: Bool
    }

    /// Meeting candidates for one local day from the selected Google and
    /// Apple calendars, for the import sheet. Nothing is cached.
    func calendarDayEvents(on day: Date) async -> CalendarDayEventsResult {
        let interval = CalendarDayEvents.dayInterval(containing: day)
        let appleIDs = await MainActor.run { readableAppleCalendarIDs }
        // Browsing days in the import sheet must not change Google health.
        let google = await googleCalendarEventFetch(from: interval.start, to: interval.end, reportsHealth: false)
        let apple: [CalendarEvent]? = appleIDs.isEmpty
            ? nil
            : await MainActor.run {
                appleCalendarService.events(calendarIDs: appleIDs, from: interval.start, to: interval.end)
            }
        let merged = (try? CalendarEventCollection.combine(google: google, apple: apple).events) ?? []
        var googleFailed = false
        var googleReadable = false
        for account in google {
            if case .failure = account.result { googleFailed = true }
            if account.hadPartialFailure { googleFailed = true }
            // Readable only when some calendar was read, even with no
            // events that day.
            if !account.readCalendarIDs.isEmpty { googleReadable = true }
        }
        return CalendarDayEventsResult(
            events: CalendarDayEvents.meetingCandidates(merged),
            googleFailed: googleFailed,
            // A connection whose token cannot be refreshed reads nothing, so
            // it shows Calendar Settings like no connection at all.
            hasReadableSource: googleReadable || !appleIDs.isEmpty
        )
    }

    private func calendarMatchForHistoryItem(jobID: UUID) async -> CalendarEventMatch? {
        guard let job = await MainActor.run(body: { activeTranscriptionJobs[jobID] }) else {
            os_log(.info, log: calendarLog, "Calendar match skipped: missing transcription job %{public}@", jobID.uuidString)
            return nil
        }
        guard !job.isImportedAudio else {
            os_log(.info, log: calendarLog, "Calendar match skipped: imported audio job %{public}@", jobID.uuidString)
            return nil
        }
        // A recording started from a meeting reminder keeps that event, like
        // a record-only or recovered one (#622).
        if let match = Self.calendarMatch(from: job.calendarSnapshot) {
            return match
        }
        guard let recordingStartedAt = job.recordingStartedAt,
              let recordingEndedAt = job.recordingEndedAt else {
            os_log(.info, log: calendarLog, "Calendar match skipped: missing recording interval for job %{public}@", jobID.uuidString)
            return nil
        }
        return await calendarEventMatch(
            recordingStartedAt: recordingStartedAt,
            recordingEndedAt: recordingEndedAt
        )
    }

    // MARK: Calendar events found after the recording (#832)

    /// The note is still being recorded or transcribed: the stop path
    /// decides its event, so a later lookup leaves it alone.
    /// Work that saves the note from a copy read before it finished would
    /// write the event back out, so those notes wait too.
    @MainActor
    private func isNoteBusyForCalendarLookup(_ noteID: UUID) -> Bool {
        activeTranscriptionJobs[noteID] != nil
            || activeTranscriptionJobs.values.contains { $0.liveNoteID == noteID }
            || retryingItemIDs.contains(noteID)
            || postProcessingNoteIDs.contains(noteID)
            || meetingSummaryGeneratingNoteIDs.contains(noteID)
    }

    /// Matches recent notes that have no event against events a calendar
    /// refresh already read, and saves each one found as a suggestion.
    @MainActor
    func attachCalendarMatchesToRecentNotes(from events: [CalendarEvent], now: Date = Date()) {
        guard !events.isEmpty else { return }
        for item in pipelineHistory where CalendarMatchLookup.isRecentCandidate(
            calendarMatch: item.calendarMatch,
            recordingStartedAt: item.recordingStartedAt,
            recordingEndedAt: item.recordingEndedAt,
            now: now
        ) {
            guard let start = item.recordingStartedAt, let end = item.recordingEndedAt,
                  let event = CalendarEventMatcher.bestMatch(
                    recordingStartedAt: start,
                    recordingEndedAt: end,
                    events: events
                  ) else { continue }
            attachCalendarMatchIfMissing(
                noteID: item.id,
                match: event.match(
                    accountID: event.provider == .apple ? Self.appleCalendarAccountID : nil,
                    source: .overlapSuggestion,
                    titleState: .suggested
                )
            )
        }
    }

    /// When recent notes were last looked up.
    @MainActor private var recentCalendarMatchLookupAt: Date?
    @MainActor private var recentCalendarMatchTask: Task<Void, Never>?
    /// A lookup asked for while one ran; it runs when that one ends, so new
    /// calendars or a calendar change aren't missed.
    @MainActor private var recentCalendarMatchLookupPending = false
    /// A calendar change that came too soon after a lookup, waiting for the
    /// rest of the interval (#848). Only one waits at a time.
    @MainActor private var recentCalendarMatchLaterLookup: Task<Void, Never>?
    private var appActivationObserver: NSObjectProtocol?

    /// Looks up the events of recent notes that have none (#832), apart
    /// from meeting reminders: on launch and when Quill comes forward (at
    /// most every 15 minutes), when Apple Calendar changes (at most every
    /// minute; a change within the minute looks when the minute ends), and
    /// when calendars are chosen (at once). Nothing is read when no recent
    /// note lacks an event, and only the span of those recordings is read.
    @MainActor
    func lookUpRecentCalendarMatches(
        minimumInterval: TimeInterval = CalendarMatchLookup.refreshInterval,
        lookLaterIfSkipped: Bool = false,
        now: Date = Date()
    ) {
        guard hasSelectedCalendarSource else { return }
        guard recentCalendarMatchTask == nil else {
            recentCalendarMatchLookupPending = true
            return
        }
        if let wait = CalendarMatchLookup.waitBeforeLookup(
            lastLookupAt: recentCalendarMatchLookupAt,
            minimumInterval: minimumInterval,
            now: now
        ) {
            if lookLaterIfSkipped { lookUpRecentCalendarMatchesLater(after: wait) }
            return
        }
        let recordings = pipelineHistory.compactMap { item -> (start: Date, end: Date)? in
            guard CalendarMatchLookup.isRecentCandidate(
                calendarMatch: item.calendarMatch,
                recordingStartedAt: item.recordingStartedAt,
                recordingEndedAt: item.recordingEndedAt,
                now: now
            ), !isNoteBusyForCalendarLookup(item.id),
                  let start = item.recordingStartedAt, let end = item.recordingEndedAt else { return nil }
            return (start, end)
        }
        guard let range = CalendarMatchLookup.lookupRange(for: recordings) else { return }
        recentCalendarMatchLookupAt = now
        recentCalendarMatchTask = Task { [weak self] in
            guard let self else { return }
            let read = await self.readCalendarEventsForMatching(from: range.start, to: range.end)
            await MainActor.run {
                // A calendar that wasn't read could hold a better event, and
                // events from an account changed since aren't its own now:
                // look again with the accounts as they are.
                if read.isComplete, self.googleReadIsCurrent(read.google) {
                    self.attachCalendarMatchesToRecentNotes(from: read.events, now: now)
                } else if read.isComplete {
                    self.recentCalendarMatchLookupPending = true
                }
                self.recentCalendarMatchTask = nil
                if self.recentCalendarMatchLookupPending {
                    self.recentCalendarMatchLookupPending = false
                    self.lookUpRecentCalendarMatches(minimumInterval: 0)
                }
            }
        }
    }

    /// Not cancelled when another lookup runs first: that one may have had
    /// no note to read or not read every calendar, and one more read within
    /// the minute is cheap.
    @MainActor
    private func lookUpRecentCalendarMatchesLater(after wait: TimeInterval) {
        guard recentCalendarMatchLaterLookup == nil else { return }
        recentCalendarMatchLaterLookup = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard let self else { return }
            self.recentCalendarMatchLaterLookup = nil
            self.lookUpRecentCalendarMatches(minimumInterval: 0)
        }
    }

    /// Every chosen calendar's events in the span, for matching notes
    /// (#832), without changing the calendar's status. `readCalendarIDs`
    /// holds the calendars read in full; `isComplete` is true when that is
    /// every chosen one.
    private func readCalendarEventsForMatching(
        from start: Date,
        to end: Date
    ) async -> (events: [CalendarEvent], readCalendarIDs: Set<String>, isComplete: Bool, google: [GoogleAccountEventsResult]) {
        let appleIDs = await MainActor.run { readableAppleCalendarIDs }
        let google = await googleCalendarEventFetch(from: start, to: end, reportsHealth: false)
        let (apple, appleReadIDs): ([CalendarEvent]?, Set<String>) = appleIDs.isEmpty
            ? (nil, [])
            : await MainActor.run {
                (
                    appleCalendarService.events(calendarIDs: appleIDs, from: start, to: end),
                    appleCalendarService.existingCalendarIDs(appleIDs)
                )
            }
        let events = (try? CalendarEventCollection.combine(google: google, apple: apple).events) ?? []
        var readIDs = appleReadIDs
        for account in google {
            readIDs.formUnion(account.readCalendarIDs)
        }
        // An account only the person can bring back doesn't hold the
        // others up; a passing failure waits for the next try (#929).
        return (events, readIDs, GoogleCalendarMatchCompleteness.isComplete(google) && appleReadIDs == appleIDs, google)
    }

    /// Whether Google events read for matching still belong to the accounts
    /// as they are now; checked right before a match is saved.
    @MainActor
    private func googleReadIsCurrent(_ google: [GoogleAccountEventsResult]) -> Bool {
        GoogleCalendarReadCurrency.isCurrent(
            google,
            accounts: googleCalendarAccounts.map(\.record),
            generations: googleAccountGenerations
        )
    }

    @MainActor
    private func observeAppActivationForCalendarMatches() {
        guard appActivationObserver == nil else { return }
        appActivationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.lookUpRecentCalendarMatches() }
        }
    }

    /// When opening a note last looked up its event, by note, on this Mac.
    @MainActor private var calendarLookupOnOpenAt: [UUID: Date] = [:]

    /// Opening a note checks its event against the calendar (#832), at
    /// most every 5 minutes per note, whatever its age: a note with no event
    /// gets one, and a note whose suggested event was deleted gets the event
    /// now at that time. Nothing changes the calendar's status.
    @MainActor
    func lookUpCalendarMatchOnOpen(noteID: UUID, now: Date = Date()) {
        guard hasSelectedCalendarSource,
              let item = pipelineHistory.first(where: { $0.id == noteID }),
              CalendarMatchLookup.shouldCheckOnOpen(
                recordingStartedAt: item.recordingStartedAt,
                recordingEndedAt: item.recordingEndedAt,
                lastCheckedAt: calendarLookupOnOpenAt[noteID],
                now: now
              ),
              !isNoteBusyForCalendarLookup(noteID),
              let start = item.recordingStartedAt, let end = item.recordingEndedAt else { return }
        calendarLookupOnOpenAt = calendarLookupOnOpenAt.filter {
            now.timeIntervalSince($0.value) < CalendarMatchLookup.noteOpenInterval
        }
        calendarLookupOnOpenAt[noteID] = now
        let saved = item.calendarMatch
        Task { [weak self] in
            guard let self else { return }
            let read = await self.readCalendarEventsForMatching(from: start, to: end)
            // With a calendar unread, a better event or the saved one could
            // be in it: leave the note as it is.
            guard read.isComplete, let event = CalendarMatchLookup.eventToSuggest(
                saved: saved,
                events: read.events,
                readCalendarIDs: read.readCalendarIDs,
                recordingStartedAt: start,
                recordingEndedAt: end
            ) else { return }
            let match = event.match(
                accountID: event.provider == .apple ? Self.appleCalendarAccountID : nil,
                source: .overlapSuggestion,
                titleState: .suggested
            )
            await MainActor.run {
                // Events from an account changed since aren't its own now.
                guard self.googleReadIsCurrent(read.google) else { return }
                self.replaceCalendarMatch(noteID: noteID, saved: saved, with: match)
            }
        }
    }

    /// Saves `match` as the note's suggested event in place of `saved`,
    /// unless the note's event changed meanwhile or it is busy. A title the
    /// deleted event gave the note stays its title.
    @MainActor
    private func replaceCalendarMatch(noteID: UUID, saved: CalendarEventMatch?, with match: CalendarEventMatch) {
        guard let index = pipelineHistory.firstIndex(where: { $0.id == noteID }),
              pipelineHistory[index].calendarMatch == saved else { return }
        guard saved != nil else {
            attachCalendarMatchIfMissing(noteID: noteID, match: match)
            return
        }
        guard historyAcceptsBackgroundMutation(), !isNoteBusyForCalendarLookup(noteID) else { return }
        let item = pipelineHistory[index]
        let keptTitle = item.customTitle ?? saved?.appliedTitle
        let updated = item.withCustomTitle(keptTitle).withCalendarMatch(match)
        do {
            try pipelineHistoryStore.update(updated)
            pipelineHistory[index] = updated
        } catch {
            os_log(.error, log: calendarLog, "Calendar match could not be saved: %{public}@", error.localizedDescription)
        }
    }

    /// Saves `match` on the note unless it got an event meanwhile, from this
    /// Mac or another device, or is being recorded or transcribed.
    @MainActor
    private func attachCalendarMatchIfMissing(noteID: UUID, match: CalendarEventMatch) {
        guard historyAcceptsBackgroundMutation(),
              let index = pipelineHistory.firstIndex(where: { $0.id == noteID }),
              pipelineHistory[index].calendarMatch == nil,
              !isNoteBusyForCalendarLookup(noteID) else { return }
        let updated = pipelineHistory[index].withCalendarMatch(match)
        do {
            try pipelineHistoryStore.update(updated)
            pipelineHistory[index] = updated
        } catch {
            os_log(.error, log: calendarLog, "Calendar match could not be saved: %{public}@", error.localizedDescription)
        }
    }

    /// The calendar title suggestion, as every device dismisses it.
    static func syncedCalendarTitleSuggestion(_ match: CalendarEventMatch) -> NoteNoticeDismissals.Notice {
        .calendarTitleSuggestion(calendarID: match.calendarID, eventID: match.eventID, title: match.title)
    }

    /// The person closed this note's calendar suggestion, on any device.
    func isCalendarTitleSuggestionDismissed(_ item: PipelineHistoryItem) -> Bool {
        guard let match = item.calendarMatch else { return false }
        return noticeDismissalsByNoteID[item.id]?.isDismissed(Self.syncedCalendarTitleSuggestion(match)) == true
    }

    /// Closes the note's calendar suggestion on every device, for this
    /// event (#832). If the store can't save it, it stays closed on this Mac
    /// until the app quits.
    @MainActor
    func dismissCalendarTitleSuggestion(_ item: PipelineHistoryItem) {
        guard let match = item.calendarMatch else { return }
        let notice = Self.syncedCalendarTitleSuggestion(match)
        dismissConditionalNotice(notice, noteID: item.id) {
            rememberNoticeDismissal(notice, noteID: item.id)
        }
    }

    /// Applies the suggestion: saves the title and closes the suggestion,
    /// so editing the title later doesn't bring it back (#832). The event
    /// stays suggested, so clearing the title goes back to the date title.
    @MainActor
    func applyCalendarTitleSuggestion(_ item: PipelineHistoryItem, title: String) {
        updateHistoryItemTitle(id: item.id, title: title)
        // Only once the title is saved, or the row would go with nothing kept.
        guard pipelineHistory.first(where: { $0.id == item.id })?.customTitle
                == NoteTitleResolver.normalizedCustomTitle(title) else { return }
        dismissCalendarTitleSuggestion(item)
    }

    @MainActor
    @discardableResult
    private func recordPipelineHistoryEntry(
        jobID: UUID,
        rawTranscript: String,
        postProcessedTranscript: String,
        postProcessingPrompt: String,
        systemPrompt: String,
        context: AppContext,
        processingStatus: String,
        intent: SessionIntent,
        audioFileName: String? = nil,
        useLocalTranscriptionOverride: Bool? = nil,
        localTranscriptionModelIDOverride: String? = nil,
        usedContextCaptureOverride: Bool? = nil,
        usedPostProcessingOverride: Bool? = nil,
        transcriptionLanguageCodeOverride: String? = nil,
        spokenLanguage: SpokenLanguageResolution? = nil,
        customVocabularyOverride: String? = nil,
        customSystemPromptOverride: String? = nil,
        calendarMatch: CalendarEventMatch? = nil,
        aiProcessingOutcome: AIProcessingOutcome = .succeeded,
        transcriptionFinished: Bool = false
    ) -> Bool {
        guard !isHistoryRecoveryOperationInProgress else { return false }
        let existingID = activeTranscriptionJobs[jobID]?.liveNoteID
        let existingEntry = existingID.flatMap { id in
            pipelineHistory.first(where: { $0.id == id })
        }
        let previousTranscriptFileName = existingEntry?.transcriptFileName
        let transcriptFileName = try? noteAssetStore.saveTranscript(
            rawTranscript: rawTranscript,
            postProcessedTranscript: postProcessedTranscript
        )
        updateTranscriptionJob(jobID) {
            $0.liveNoteID = nil
            $0.audioFileName = audioFileName
        }
        let journalRecordingID = audioFileName.flatMap(
            recordingJournalID(forAudioFileName:)
        )
        let isJournalAudioFile = journalRecordingID != nil
        let entryID = existingID ?? (journalRecordingID ?? UUID())
        let effectiveSpokenLanguage = spokenLanguage ?? existingEntry?.spokenLanguage
        let entry = PipelineHistoryItem(
            intent: intent.persistedIntent,
            selectedText: intent.persistedSelectedText,
            capturedSelection: context.selectedText,
            id: entryID,
            timestamp: existingEntry?.timestamp ?? activeTranscriptionJobs[jobID]?.startedAt ?? Date(),
            recordingStartedAt: activeTranscriptionJobs[jobID]?.recordingStartedAt ?? existingEntry?.recordingStartedAt,
            recordingEndedAt: activeTranscriptionJobs[jobID]?.recordingEndedAt ?? existingEntry?.recordingEndedAt,
            calendarMatch: calendarMatch ?? existingEntry?.calendarMatch,
            rawTranscript: rawTranscript,
            postProcessedTranscript: postProcessedTranscript,
            postProcessingPrompt: postProcessingPrompt,
            systemPrompt: systemPrompt,
            contextSummary: context.contextSummary,
            contextSystemPrompt: context.contextSystemPrompt,
            contextPrompt: context.contextPrompt,
            contextScreenshotDataURL: context.screenshotDataURL,
            contextScreenshotStatus: context.screenshotError
                ?? "available (\(context.screenshotMimeType ?? "image"))",
            postProcessingStatus: processingStatus,
            aiProcessingOutcome: aiProcessingOutcome.pipelineHistoryStatus,
            debugStatus: debugStatusMessage,
            customVocabulary: customVocabularyOverride ?? customVocabulary,
            customSystemPrompt: customSystemPromptOverride ?? customSystemPrompt,
            audioFileName: audioFileName,
            usedLocalTranscription: useLocalTranscriptionOverride ?? useLocalTranscription,
            usedContextCapture: usedContextCaptureOverride ?? !disableContextCapture,
            usedPostProcessing: usedPostProcessingOverride ?? !disablePostProcessing,
            transcriptionLanguageCode: transcriptionLanguageCodeOverride ?? transcriptionLanguage.code,
            spokenLanguageCode: effectiveSpokenLanguage?.languageCode,
            spokenLanguageResolution: effectiveSpokenLanguage?.source,
            meetingSummaryAttempt: existingEntry?.meetingSummaryAttempt,
            localTranscriptionModelID: localTranscriptionModelIDOverride ?? localTranscriptionModel.id,
            transcriptFileName: transcriptFileName,
            contextAppName: context.appName,
            contextBundleIdentifier: context.bundleIdentifier,
            contextWindowTitle: context.windowTitle,
            customTitle: existingEntry?.customTitle,
            meetingSummaryJSON: existingEntry?.meetingSummaryJSON,
            deletedAt: existingEntry?.deletedAt,
            fieldClock: existingEntry?.fieldClock
        )
        var historySaved = false
        do {
            if existingID != nil {
                try pipelineHistoryStore.update(entry)
                if let previousTranscriptFileName,
                   previousTranscriptFileName != transcriptFileName,
                   !pipelineHistory.contains(where: {
                       $0.id != existingID
                           && $0.transcriptFileName == previousTranscriptFileName
                   }) {
                    try? noteAssetStore.deleteTranscript(
                        fileName: previousTranscriptFileName
                    )
                }
            } else {
                let removedStoredFiles = try appendPipelineHistoryItem(entry)
                for removedAssets in removedStoredFiles {
                    cleanupDeletedPipelineHistoryAssets(removedAssets)
                }
            }
            updatePipelineHistoryItem(entry)
            historySaved = true
            if transcriptionFinished, audioFileName != nil {
                markNoteAudioUsed(entryID)
            }
            if let journalRecordingID {
                completePromotedRecordingJournal(
                    recordingID: journalRecordingID
                )
            }
        } catch {
            if existingID == nil, !isJournalAudioFile {
                try? noteAssetStore.deleteAssets(
                    audioFileName: audioFileName,
                    transcriptFileName: transcriptFileName
                )
            } else if let transcriptFileName {
                try? noteAssetStore.deleteTranscript(
                    fileName: transcriptFileName
                )
            }
            let issue = self.userIssue(for: error)
            errorMessage = issue.record.presentation().compactMessage
        }

        // MCP notification
        if historySaved,
           !postProcessedTranscript.isEmpty,
           let callback = onTranscriptionCompleted {
            let context = mcpAdditionalContext
            mcpAdditionalContext = ""
            callback(postProcessedTranscript, context)
        }
        return historySaved
    }

    private func startRealtimeStreamingIfEnabled() {
        guard realtimeStreamingEnabled, !useLocalTranscription else { return }
        let trimmedBase = resolvedTranscriptionBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            os_log(.info, log: recordingLog, "realtime streaming requested but base URL is empty — skipping")
            return
        }
        let model = realtimeStreamingModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let realtimeLanguageConfiguration = RealtimeTranscriptionLanguageConfiguration(
            transcriptionLanguage: transcriptionLanguage
        )
        let config = RealtimeTranscriptionService.Configuration(
            baseURL: trimmedBase,
            apiKey: resolvedTranscriptionAPIKey,
            model: model,
            language: realtimeLanguageConfiguration.requestLanguage
        )
        let service = RealtimeTranscriptionService(config: config)
        do {
            try service.start()
        } catch {
            os_log(.error, log: recordingLog, "failed to start realtime service: %{public}@", error.localizedDescription)
            return
        }
        realtimeService = service
        self.realtimeLanguageConfiguration = realtimeLanguageConfiguration
        setActiveRecorderPCMHandler { [weak service] data in
            service?.appendPCM16(data)
        }
    }

    private func tearDownRealtimeService() {
        setActiveRecorderPCMHandler(nil)
        realtimeService?.cancel()
        realtimeService = nil
        realtimeLanguageConfiguration = nil
    }

    @MainActor
    private func attachLiveTranscriber(
        _ transcriber: any LiveTranscriber,
        recordingSessionID: UUID,
        liveNoteID: UUID
    ) {
        liveTranscriber = transcriber
        if !transcriber.handlesRecording {
            setActiveRecorderPCMHandler { [weak transcriber] data in
                transcriber?.appendPCM16(data)
            }
        }

        // The active recorder's level publisher already drives the waveform;
        // a second per-buffer stream would double overlay redraws.
        if transcriber.handlesRecording {
            transcriber.onAudioLevel = { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isCurrentRecordingSession(recordingSessionID) else { return }
                    self.overlayManager.updateAudioLevel(level)
                }
            }
        }

        // Each partial replaces a published history item and re-renders every
        // AppState observer, so deliver only the latest text at a bounded cadence.
        let feed = LiveTranscriptSegmentFeed(
            interval: Self.liveTranscriptUpdateInterval
        ) { [weak self] text in
            MainActor.assumeIsolated {
                guard let self,
                      self.isCurrentRecordingSession(recordingSessionID),
                      self.currentRecordingLiveNoteID == liveNoteID else { return }
                let prefix = self.liveTranscriptionSession?.displayPrefix ?? ""
                self.updateLiveNoteTranscript(
                    noteID: liveNoteID,
                    LiveTranscriptSegments.joined([prefix, text])
                )
            }
        }
        liveTranscriptionSession?.feed = feed
        transcriber.onPartialResult = { text in
            feed.submit(text)
        }
    }

    /// Ends the live transcriber of the input being switched away from and keeps
    /// its text for the live note and the final transcript. Returns whether live
    /// transcription should restart on the new input.
    ///
    /// Ending an Apple Speech session can stall for a few hundred ms, and this
    /// runs from the audio-source menu action, so the old transcriber is
    /// finalized and released off the main thread.
    @MainActor
    private func finishLiveTranscriberSegmentForInputSwitch() -> Bool {
        guard var session = liveTranscriptionSession else {
            if let transcriber = liveTranscriber {
                liveTranscriber = nil
                DispatchQueue.global(qos: .utility).async {
                    transcriber.cancel()
                }
            }
            return false
        }
        if let transcriber = liveTranscriber {
            liveTranscriber = nil
            transcriber.onPartialResult = nil
            let latestPartial = session.feed?.finish() ?? ""
            session.displayPrefix = LiveTranscriptSegments.joined([session.displayPrefix, latestPartial])
            session.finishedSegments.append(Task.detached {
                try? await transcriber.finalize()
            })
        }
        session.feed = nil
        session.isRestartPending = true
        liveTranscriptionSession = session
        if let liveNoteID = currentRecordingLiveNoteID {
            updateLiveNoteTranscript(noteID: liveNoteID, session.displayPrefix)
        }
        return true
    }

    /// Starts a live transcriber for the new input off the main thread. It is
    /// attached by `settleReplacementLiveTranscriber` once the new recorder runs.
    @MainActor
    private func startReplacementLiveTranscriber(
        recordingSessionID: UUID,
        switchToken: UUID
    ) -> Task<(any LiveTranscriber)?, Never>? {
        guard let session = liveTranscriptionSession, session.isRestartPending else { return nil }
        liveTranscriptionSession?.pendingRestartToken = switchToken
        guard let transcriber = session.model.makeLiveTranscriber() else {
            markLiveTranscriptionIncomplete(recordingSessionID: recordingSessionID)
            return nil
        }
        let locale = session.locale
        return Task.detached {
            do {
                try await transcriber.start(locale: locale)
                return transcriber
            } catch {
                os_log(.error, log: recordingLog, "live transcriber restart after input switch failed: %{public}@", error.localizedDescription)
                transcriber.cancel()
                return nil
            }
        }
    }

    /// Attaches the replacement transcriber when its input switch completed for
    /// the current recording; otherwise releases it off the main thread.
    @MainActor
    private func settleReplacementLiveTranscriber(
        _ pendingTranscriber: Task<(any LiveTranscriber)?, Never>?,
        recordingSessionID: UUID,
        switchToken: UUID
    ) {
        guard let pendingTranscriber else { return }
        Task { @MainActor [weak self] in
            let transcriber = await pendingTranscriber.value
            guard let self,
                  self.isCurrentRecordingSession(recordingSessionID),
                  self.activeInputSwitchToken == nil,
                  self.liveTranscriptionSession?.pendingRestartToken == switchToken,
                  let liveNoteID = self.currentRecordingLiveNoteID else {
                if let transcriber {
                    DispatchQueue.global(qos: .utility).async {
                        transcriber.cancel()
                    }
                }
                return
            }
            guard let transcriber else {
                self.markLiveTranscriptionIncomplete(recordingSessionID: recordingSessionID)
                return
            }
            self.liveTranscriptionSession?.isRestartPending = false
            self.liveTranscriptionSession?.pendingRestartToken = nil
            self.attachLiveTranscriber(
                transcriber,
                recordingSessionID: recordingSessionID,
                liveNoteID: liveNoteID
            )
        }
    }

    @MainActor
    private func markLiveTranscriptionIncomplete(recordingSessionID: UUID) {
        guard isCurrentRecordingSession(recordingSessionID) else { return }
        liveTranscriptionSession?.isRestartPending = false
        liveTranscriptionSession?.pendingRestartToken = nil
        liveTranscriptionSession?.isIncomplete = true
    }

    /// Returns the live transcript for a stopped recording, or nil to fall back
    /// to transcribing the recorded file.
    nonisolated private static func finalizeLiveTranscript(
        current: (any LiveTranscriber)?,
        finishedSegments: [Task<String?, Never>],
        isIncomplete: Bool
    ) async throws -> String? {
        guard !finishedSegments.isEmpty || isIncomplete else {
            return try await current?.finalize()
        }
        var segments: [String?] = []
        for segment in finishedSegments {
            segments.append(await segment.value)
        }
        if let current {
            segments.append(try? await current.finalize())
        }
        return LiveTranscriptSegments.finalTranscript(
            segments: segments,
            isIncomplete: isIncomplete
        )
    }

    @MainActor
    private func startContextCapture() {
        contextCaptureTask?.cancel()
        capturedContext = nil

        guard isAIProcessingChoiceCompatible(contextBackendChoice, for: .context) else {
            disableContextCapture = true
            updateContextModelCapabilityWarning()
            return
        }

        guard !disableContextCapture else {
            return
        }


        let contextService = contextService
        contextCaptureTask = Task { [weak self] in
            guard let self else { return nil }
            let context = await contextService.collectContext()
            guard !Task.isCancelled else { return nil }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.capturedContext = context
                self.handleScreenshotCaptureIssue(context.screenshotError)
            }
            return context
        }
    }

    // Old notes may still carry a placeholder or failure sentence in their
    // stored contextSummary; those and a genuinely empty summary count as
    // "no usable context" rather than real captured activity.
    private static func isPlaceholderContextSummary(_ summary: String) -> Bool {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || ContextInferenceFailure.isFailureSummary(trimmed)
    }

    // Context is only worth injecting into post-processing when it was
    // successfully captured: real (non-placeholder) activity text, and no
    // issue of any severity was recorded while collecting it. A recorded
    // issue means the capture failed, even when it is only ever shown to
    // the user as a warning.
    private static func isUsableCapturedContext(_ context: AppContext) -> Bool {
        guard !isPlaceholderContextSummary(context.currentActivity) else { return false }
        guard context.userIssueRecord == nil else { return false }
        return true
    }

    // Context capture being turned off is intentional and already produces an
    // empty, issue-free context (see fallbackContextAtStop). Only sanitize
    // when capture is enabled but did not actually succeed: drop the
    // placeholder/error text instead of injecting it, and surface a warning
    // (not an error) so the note still shows as completed.
    private static func sanitizedCapturedContext(
        _ context: AppContext,
        contextCaptureDisabled: Bool
    ) -> AppContext {
        guard !contextCaptureDisabled else { return context }
        guard !isUsableCapturedContext(context) else { return context }
        return AppContext(
            appName: context.appName,
            bundleIdentifier: context.bundleIdentifier,
            windowTitle: context.windowTitle,
            selectedText: context.selectedText,
            currentActivity: "",
            contextSystemPrompt: context.contextSystemPrompt,
            contextPrompt: context.contextPrompt,
            screenshotDataURL: context.screenshotDataURL,
            screenshotMimeType: context.screenshotMimeType,
            screenshotError: context.screenshotError,
            userIssueRecord: context.userIssueRecord ?? QuillUserIssueRecord(code: .contextUnavailable)
        )
    }

    private func fallbackContextAtStop() -> AppContext {
        let frontmostApp = NSWorkspace.shared.frontmostApplication
        let windowTitle = focusedWindowTitle(for: frontmostApp)
        // Context capture being off is an intentional setting, not a failure.
        // Leave currentActivity empty so post-processing runs genuinely
        // text-only (empty CONTEXT in the prompt, nothing to echo back) and the
        // note shows no context line — instead of injecting a placeholder
        // sentence that reads like an error.
        let currentActivity = disableContextCapture
            ? ""
            : "Could not refresh app context at stop time; using text-only post-processing."
        let screenshotError = disableContextCapture
            ? "Context capture disabled"
            : "No app context captured before stop"
        return AppContext(
            appName: frontmostApp?.localizedName,
            bundleIdentifier: frontmostApp?.bundleIdentifier,
            windowTitle: windowTitle,
            selectedText: nil,
            currentActivity: currentActivity,
            contextSystemPrompt: resolvedContextSystemPrompt(),
            contextPrompt: nil,
            screenshotDataURL: nil,
            screenshotMimeType: nil,
            screenshotError: screenshotError
        )
    }

    private func resolvedContextSystemPrompt() -> String {
        let trimmedPrompt = customContextPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedPrompt.isEmpty ? AppContextService.defaultContextPrompt : trimmedPrompt
    }

    private func focusedWindowTitle(for app: NSRunningApplication?) -> String? {
        guard let app else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        return focusedWindowTitle(from: appElement)
    }

    private func focusedWindowTitle(from appElement: AXUIElement) -> String? {
        guard let focusedWindow = accessibilityElement(from: appElement, attribute: kAXFocusedWindowAttribute as CFString) else {
            return nil
        }

        guard let windowTitle = accessibilityString(from: focusedWindow, attribute: kAXTitleAttribute as CFString) else {
            return nil
        }

        return trimmedText(windowTitle)
    }

    private func accessibilityElement(from element: AXUIElement, attribute: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success,
              let rawValue = value,
              CFGetTypeID(rawValue) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(rawValue, to: AXUIElement.self)
    }

    private func accessibilityString(from element: AXUIElement, attribute: CFString) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success, let stringValue = value as? String else { return nil }
        return stringValue
    }

    private func trimmedText(_ value: String) -> String? {
        let trimmed = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return trimmed.isEmpty ? nil : trimmed
    }

    @MainActor
    private func handleScreenshotCaptureIssue(_ message: String?) {
        guard let message, !message.isEmpty else {
            hasShownScreenshotPermissionAlert = false
            return
        }

        os_log(.error, "Screenshot capture issue: %{public}@", message)

        if isScreenCapturePermissionError(message) && !hasShownScreenshotPermissionAlert {
            hasScreenRecordingPermission = false
            guard currentSessionIntent.isCommandMode else { return }
            errorMessage = message
            hasShownScreenshotPermissionAlert = true

            // Permission errors are fatal — preserve committed audio for recovery.
            tearDownRealtimeService()
            preserveActiveSegmentedJournalForRecovery()
            discardCurrentRecordingNote()
            cancelActiveAudioRecorder()
            audioLevelCancellable?.cancel()
            audioLevelCancellable = nil
            pauseRecordingInputHints()
            contextCaptureTask?.cancel()
            contextCaptureTask = nil
            capturedContext = nil
            isRecording = false
            syncCriticalDictationActivity()
            restoreAudioInterruptionIfNeeded()
            shortcutSessionController.reset()
            activeRecordingTriggerMode = nil
            statusText = localizedCatalogString("Screenshot Required")
            dismissTranscribingOverlay()

            playAlertSound(named: "Basso")
            showScreenshotPermissionAlert(message: localizedCatalogString("Screen Recording access was not granted."))
        }
        // Non-permission errors (transient failures) — continue recording without context
    }

    private func isScreenCapturePermissionError(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return lowered.contains("screen recording permission not granted")
            || lowered.contains("requires screen recording permission")
    }

    private func showScreenshotPermissionAlert(message: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.showScreenshotPermissionAlert(message: message)
            }
            return
        }
        // The same recording start may already have opened the guide for
        // system audio; one permission window at a time (#370).
        if MainActor.assumeIsolated({ isPermissionGuidePresented }) {
            return
        }

        let alert = NSAlert()
        alert.messageText = localizedCatalogString("Screen Recording Permission Required")
        alert.informativeText = LocalizedUserMessage.screenRecordingPermission(detail: message)
        alert.alertStyle = .critical
        alert.addButton(withTitle: localizedCatalogString("Open System Settings"))
        alert.addButton(withTitle: localizedCatalogString("Dismiss"))
        alert.icon = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: nil)

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            // The guard above keeps this on the main thread.
            MainActor.assumeIsolated { openScreenCaptureSettings() }
        }
    }

    @MainActor
    func toggleDebugOverlay() {
        if isDebugOverlayActive {
            stopDebugOverlay()
        } else {
            startDebugOverlay()
        }
    }

    private func startDebugOverlay() {
        isDebugOverlayActive = true
        clearPendingOverlayDismissToken()
        overlayManager.showRecording()

        // Simulate audio levels with a timer
        var phase: Double = 0.0
        debugOverlayTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            phase += 0.15
            // Generate a fake audio level that oscillates like speech
            let base = 0.3 + 0.2 * sin(phase)
            let noise = Float.random(in: -0.15...0.15)
            let level = min(max(Float(base) + noise, 0.0), 1.0)
            self.overlayManager.updateAudioLevel(level)
        }
    }

    @MainActor
    private func stopDebugOverlay() {
        debugOverlayTimer?.invalidate()
        debugOverlayTimer = nil
        isDebugOverlayActive = false
        clearPendingOverlayDismissToken()
        dismissTranscribingOverlay()
    }

    private func clearPendingOverlayDismissToken() {
        pendingOverlayDismissToken = nil
    }

    @MainActor
    func showDebugMeetingReminderOverlay() {
        let now = Date()
        let event = CalendarEvent(
            id: "debug-meeting-reminder-\(UUID().uuidString)",
            calendarID: "primary",
            title: "Team Standup",
            start: now.addingTimeInterval(600),
            end: now.addingTimeInterval(1_800),
            isAllDay: false,
            attendees: []
        )
        let schedule = CalendarRecordingReminderSchedule(
            identifier: "debug-meeting-reminder:\(UUID().uuidString)",
            fireDate: now,
            event: event,
            delivery: .immediate
        )
        Task { [weak self] in
            _ = await self?.meetingReminderOverlayManager.presentCalendarRecordingReminder(schedule) { _ in }
        }
    }

    @MainActor
    private func cancelTranscribingIndicatorTask() {
        transcribingIndicatorTask?.cancel()
        transcribingIndicatorTask = nil
    }

    @MainActor
    private func dismissTranscribingOverlay(resetOverlayOwner: Bool = false) {
        cancelTranscribingIndicatorTask()
        clearPendingOverlayDismissToken()
        overlayManager.dismiss()
        if resetOverlayOwner {
            overlayTranscriptionID = UUID()
        }
    }

    @MainActor
    private func prepareTranscribingOverlay(for overlayID: UUID, statusText: String, debugStatus: String) {
        guard overlayTranscriptionID == overlayID else { return }
        self.statusText = statusText
        self.debugStatusMessage = debugStatus
        cancelTranscribingIndicatorTask()
        overlayManager.showTranscribing()
    }

    // MARK: Original-field insertion (upstream #340)

    /// Delivers using the start-time target; only a definite non-insertion
    /// permits a fallback paste. An unconfirmed write leaves recovery to
    /// Paste Again instead of risking a duplicate.
    private func insertTranscriptWhenShortcutReleased(
        _ transcript: String, target: AppTextInsertionTarget?, shouldPressEnter: Bool
    ) {
        performAfterShortcutReleased { [weak self] in
            guard let self, target?.identifier == self.textInsertionTargetID else { return }
            guard let target else {
                self.showInsertionStatus("Original field unavailable — use Paste Again")
                return
            }
            if target.isFocused {
                var pendingRestore: PendingClipboardRestore?
                let pasted: Bool
                if !target.allowsTextCapture, target.isSupportedTextControl {
                    if target.identifier == self.textInsertionTargetID, target.isFocused {
                        pendingRestore = self.writeTranscriptToPasteboard(transcript)
                        pasted = target.identifier == self.textInsertionTargetID && target.isFocused
                        if pasted { self.pasteAtCursor(processIdentifier: target.processIdentifier) }
                    } else {
                        pasted = false
                    }
                } else {
                    pasted = target.pasteIfUnchanged(
                        restoringSelection: false,
                        isCurrent: { target.identifier == self.textInsertionTargetID },
                        preparePaste: { pendingRestore = self.writeTranscriptToPasteboard(transcript) },
                        paste: { self.pasteAtCursor(processIdentifier: target.processIdentifier) }
                    )
                }
                guard pasted else {
                    self.restoreClipboardIfNeeded(pendingRestore)
                    if target.identifier == self.textInsertionTargetID {
                        self.showInsertionStatus("Original field changed or unavailable — use Paste Again")
                    }
                    return
                }
                if shouldPressEnter {
                    self.pressEnterAfterPaste(target: target) { self.restoreClipboardIfNeeded(pendingRestore) }
                } else {
                    self.restoreClipboardIfNeeded(pendingRestore)
                }
                return
            }
            target.insert(
                self.transcriptTextForInsertion(transcript),
                isCurrent: { target.identifier == self.textInsertionTargetID }
            ) { insertionResult in
                guard target.identifier == self.textInsertionTargetID else { return }
                switch insertionResult {
                case .inserted:
                    // Keep the transcript on the clipboard as a paste would.
                    if !self.preserveClipboard || self.keepDictationInClipboardHistory {
                        let pendingRestore = self.writeTranscriptToPasteboard(transcript)
                        self.restoreClipboardIfNeeded(pendingRestore)
                    }
                    self.showInsertionStatus("Inserted in original field")
                    if shouldPressEnter { self.pressEnterAfterPaste(target: target) }
                case .notInserted:
                    var pendingRestore: PendingClipboardRestore?
                    self.performAtTarget(target, action: {
                        target.pasteIfUnchanged(
                            restoringSelection: true,
                            isCurrent: { target.identifier == self.textInsertionTargetID },
                            preparePaste: { pendingRestore = self.writeTranscriptToPasteboard(transcript) },
                            paste: { self.pasteAtCursor(processIdentifier: target.processIdentifier) }
                        )
                    }) { pasted in
                        guard pasted else {
                            self.restoreClipboardIfNeeded(pendingRestore)
                            if target.identifier == self.textInsertionTargetID {
                                self.showInsertionStatus("Insertion unavailable — use Paste Again")
                            }
                            return
                        }
                        guard target.identifier == self.textInsertionTargetID else {
                            self.restoreClipboardIfNeeded(pendingRestore)
                            return
                        }
                        self.showInsertionStatus("Pasted in original field")
                        if shouldPressEnter {
                            self.pressEnterAfterPaste(target: target) { self.restoreClipboardIfNeeded(pendingRestore) }
                        } else {
                            self.restoreClipboardIfNeeded(pendingRestore)
                        }
                    }
                case .unverified:
                    // An uncertain write may already have inserted the text. Never paste it again.
                    self.showInsertionStatus("Insertion unconfirmed — use Paste Again")
                case .unavailable:
                    self.showInsertionStatus("Original field changed or unavailable — use Paste Again")
                }
            }
        }
    }

    private func showInsertionStatus(_ key: String) {
        let status = localizedCatalogString(key)
        statusText = status
        scheduleReadyStatusReset(after: 3, matching: [status])
    }

    /// Activates the target only while input and destination focus still
    /// belong to this attempt; a newer user action cancels both the delayed
    /// step and the later focus restoration.
    private func performAtTarget(
        _ target: AppTextInsertionTarget, action: @escaping () -> Bool, completion: @escaping (Bool) -> Void
    ) {
        guard target.identifier == textInsertionTargetID,
              let app = NSRunningApplication(processIdentifier: target.processIdentifier), !app.isTerminated else {
            completion(false)
            return
        }
        let inputBeforeActivation = Self.userInputEventCounts()
        let targetAppElement = AXUIElementCreateApplication(target.processIdentifier)
        let targetWindowBeforeActivation = accessibilityElement(
            from: targetAppElement, attribute: kAXFocusedWindowAttribute as CFString
        )
        let targetFieldBeforeActivation = accessibilityElement(
            from: targetAppElement, attribute: kAXFocusedUIElementAttribute as CFString
        )
        let previousApp = NSWorkspace.shared.frontmostApplication
        let previousAppElement = previousApp.map { AXUIElementCreateApplication($0.processIdentifier) }
        let previousWindow = previousAppElement.flatMap {
            accessibilityElement(from: $0, attribute: kAXFocusedWindowAttribute as CFString)
        }
        let previousField = previousAppElement.flatMap {
            accessibilityElement(from: $0, attribute: kAXFocusedUIElementAttribute as CFString)
        }
        let wasMinimized = target.isMinimized
        if wasMinimized { target.setMinimized(false) }
        guard target.identifier == textInsertionTargetID,
              Self.userInputEventCounts() == inputBeforeActivation else {
            completion(false)
            return
        }
        app.activate(options: [.activateIgnoringOtherApps])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            let windowNow = self.accessibilityElement(
                from: targetAppElement, attribute: kAXFocusedWindowAttribute as CFString
            )
            let fieldNow = self.accessibilityElement(
                from: targetAppElement, attribute: kAXFocusedUIElementAttribute as CFString
            )
            guard target.identifier == self.textInsertionTargetID,
                  Self.userInputEventCounts() == inputBeforeActivation,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
                  windowNow != nil,
                  (Self.sameAccessibilityElement(windowNow, target.window)
                    || Self.sameAccessibilityElement(windowNow, targetWindowBeforeActivation)),
                  (Self.sameAccessibilityElement(fieldNow, target.element)
                    || Self.sameAccessibilityElement(fieldNow, targetFieldBeforeActivation)) else {
                completion(false)
                return
            }
            guard target.focus(),
                  target.identifier == self.textInsertionTargetID,
                  Self.userInputEventCounts() == inputBeforeActivation,
                  target.isFocused,
                  (target.window == nil || Self.sameAccessibilityElement(
                    self.accessibilityElement(from: targetAppElement, attribute: kAXFocusedWindowAttribute as CFString),
                    target.window
                  )) else {
                completion(false)
                return
            }
            let performed = action()
            let focusedElementAfterAttempt = self.accessibilityElement(
                from: targetAppElement, attribute: kAXFocusedUIElementAttribute as CFString
            )
            let focusedWindowAfterAttempt = self.accessibilityElement(
                from: targetAppElement, attribute: kAXFocusedWindowAttribute as CFString
            )
            completion(performed)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard target.identifier == self.textInsertionTargetID,
                      Self.userInputEventCounts() == inputBeforeActivation,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
                      let focusedElementAfterAttempt, let focusedWindowAfterAttempt,
                      Self.sameAccessibilityElement(
                        self.accessibilityElement(from: targetAppElement, attribute: kAXFocusedUIElementAttribute as CFString),
                        focusedElementAfterAttempt
                      ),
                      Self.sameAccessibilityElement(
                        self.accessibilityElement(from: targetAppElement, attribute: kAXFocusedWindowAttribute as CFString),
                        focusedWindowAfterAttempt
                      ) else { return }
                if wasMinimized { target.setMinimized(true) }
                if let previousWindow { AXUIElementPerformAction(previousWindow, kAXRaiseAction as CFString) }
                if let previousField {
                    AXUIElementSetAttributeValue(previousField, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                }
                if previousApp?.processIdentifier != target.processIdentifier { previousApp?.activate() }
            }
        }
    }

    /// Compares AX identity, including a retained nil focus while a
    /// background editor is blurred.
    private static func sameAccessibilityElement(_ first: AXUIElement?, _ second: AXUIElement?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        return CFEqual(first, second)
    }

    /// Samples only hardware event counters: no event contents, monitor, or
    /// stored state.
    private static func userInputEventCounts() -> [UInt32] {
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .flagsChanged, .scrollWheel]
        return types.map { CGEventSource.counterForEventType(.hidSystemState, eventType: $0) }
    }

    /// Posts Cmd-V to a process, or to the session when nil; it doesn't
    /// check which field receives it.
    private func pasteAtCursor(processIdentifier: pid_t? = nil) {
        guard dependencies.postsKeyEvents else { return }
        let source = CGEventSource(stateID: .hidSystemState)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        keyUp?.flags = .maskCommand
        if let processIdentifier {
            keyDown?.postToPid(processIdentifier)
            keyUp?.postToPid(processIdentifier)
        } else {
            keyDown?.post(tap: .cgSessionEventTap)
            keyUp?.post(tap: .cgSessionEventTap)
        }
    }

    /// Posts Return to a process, or to the session when nil; targeted
    /// callers check the field and the attempt first.
    private func pressEnter(processIdentifier: pid_t? = nil) {
        guard dependencies.postsKeyEvents else { return }
        let source = CGEventSource(stateID: .hidSystemState)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false)
        if let processIdentifier {
            keyDown?.postToPid(processIdentifier)
            keyUp?.postToPid(processIdentifier)
        } else {
            keyDown?.post(tap: .cgSessionEventTap)
            keyUp?.post(tap: .cgSessionEventTap)
        }
    }

    /// The text a paste would write, with the same trailing space, for an
    /// Accessibility insertion.
    private func transcriptTextForInsertion(_ transcript: String) -> String {
        let trimmedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if transcript.last?.isWhitespace != true,
           let last = trimmedTranscript.last,
           ".!?".contains(last) {
            return transcript + " "
        }
        return transcript
    }

    /// Writes the final transcript to the app's pasteboard (the system one,
    /// outside tests).
    /// Also handles appending necessary trailing spaces, declaring transient
    /// types for clipboard managers, and saving the clipboard state for later restoration.
    /// - Parameter transcript: The text to be pasted.
    /// - Returns: A `PendingClipboardRestore` object if clipboard preservation is enabled, otherwise nil.
    /// Writes a dictation string to the app's pasteboard, marking it transient
    /// so well-behaved clipboard managers (Maccy, Raycast, Paste, Clipy, Flycut,
    /// etc.) skip recording it — unless the user opted to keep dictations in
    /// history. Shared by the main dictation write and the retry copy so both
    /// honor `keepDictationInClipboardHistory` consistently.
    ///
    /// See: https://github.com/nicke5012/TransientPasteboardType
    private func writeDictationStringToPasteboard(_ text: String) {
        let pasteboard = dependencies.pasteboard

        if keepDictationInClipboardHistory {
            // Plain write so clipboard managers record the dictation in history.
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        } else {
            // Declare standard transient types alongside .string. The text still
            // pastes normally via Cmd-V — only clipboard history is affected.
            let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
            let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
            let autoGeneratedType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
            let legacyTransientType = NSPasteboard.PasteboardType("de.petermaurer.TransientPasteboardType")

            pasteboard.declareTypes([
                .string,
                transientType,
                concealedType,
                autoGeneratedType,
                legacyTransientType
            ], owner: nil)

            pasteboard.setString(text, forType: .string)

            // Populate empty values for the marker types — some clipboard managers
            // check the data presence rather than just the declared type.
            pasteboard.setString("", forType: transientType)
            pasteboard.setString("", forType: concealedType)
            pasteboard.setString("", forType: autoGeneratedType)
            pasteboard.setString("", forType: legacyTransientType)
        }
    }

    private func writeTranscriptToPasteboard(_ transcript: String) -> PendingClipboardRestore? {
        let pasteboard = dependencies.pasteboard
        let snapshot = preserveClipboard ? PreservedPasteboardSnapshot(pasteboard: pasteboard) : nil

        let textToWrite = transcriptTextForInsertion(transcript)

        writeDictationStringToPasteboard(textToWrite)

        guard let snapshot else { return nil }
        return PendingClipboardRestore(
            snapshot: snapshot,
            expectedChangeCount: pasteboard.changeCount,
            writtenTranscript: textToWrite
        )
    }

    private func restoreClipboardIfNeeded(_ pendingRestore: PendingClipboardRestore?) {
        guard let pendingRestore else { return }

        // Some apps consume Cmd-V asynchronously, so restoring too quickly can paste
        // the pre-dictation clipboard instead of the transcript.
        let pasteboard = dependencies.pasteboard
        DispatchQueue.main.asyncAfter(deadline: .now() + clipboardRestoreDelay) {
            // A bare changeCount check is too strict: browsers, iCloud Universal
            // Clipboard sync, and other background apps bump the change count
            // without the user copying anything, which left the transcript
            // stranded on the clipboard. Restore when nothing changed, or when the
            // clipboard still holds exactly the transcript we wrote (so the user
            // has not deliberately copied something new that we would clobber).
            let clipboardStillHoldsTranscript =
                pasteboard.string(forType: .string) == pendingRestore.writtenTranscript
            guard pasteboard.changeCount == pendingRestore.expectedChangeCount
                || clipboardStillHoldsTranscript else { return }
            pendingRestore.snapshot.restore(to: pasteboard)
        }
    }

    private func performAfterShortcutReleased(attempt: Int = 0, action: @escaping () -> Void) {
        let maxAttempts = 24
        if hotkeyManager.hasPressedShortcutInputs && attempt < maxAttempts {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
                self?.performAfterShortcutReleased(attempt: attempt + 1, action: action)
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + pasteAfterShortcutReleaseDelay) {
            action()
        }
    }

    private func pasteAtCursorWhenShortcutReleased(completion: (() -> Void)? = nil) {
        performAfterShortcutReleased { [weak self] in
            self?.pasteAtCursor()
            completion?()
        }
    }

    /// Waits for the shortcut's release; a targeted Enter checks its field
    /// again when it's sent.
    private func pressEnterWhenShortcutReleased(
        target: AppTextInsertionTarget? = nil, completion: (() -> Void)? = nil
    ) {
        performAfterShortcutReleased { [weak self] in
            if let target {
                self?.pressEnterAtTarget(target, completion: completion)
            } else {
                self?.pressEnter()
                completion?()
            }
        }
    }

    /// Lets the paste land first; any newer input cancels a targeted Enter.
    private func pressEnterAfterPaste(target: AppTextInsertionTarget? = nil, completion: (() -> Void)? = nil) {
        let inputBeforeDelay = target.map { _ in Self.userInputEventCounts() }
        let appBeforeDelay = NSWorkspace.shared.frontmostApplication?.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + pressEnterAfterPasteDelay) { [weak self] in
            if let target {
                guard Self.userInputEventCounts() == inputBeforeDelay,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == appBeforeDelay else {
                    if let self, target.identifier == self.textInsertionTargetID {
                        self.showInsertionStatus("Original field is not focused — Enter skipped")
                    }
                    completion?()
                    return
                }
                self?.pressEnterAtTarget(target, completion: completion)
            } else {
                self?.pressEnter()
                completion?()
            }
        }
    }

    /// Sends Return only for the current target. Only a background field
    /// whose text can be read is brought forward for it; otherwise Enter is
    /// skipped.
    private func pressEnterAtTarget(_ target: AppTextInsertionTarget, completion: (() -> Void)?) {
        guard target.identifier == textInsertionTargetID else {
            completion?()
            return
        }
        if target.canSendEnter || (target.isFocused && target.isSupportedTextControl) {
            pressEnter(processIdentifier: target.processIdentifier)
            completion?()
            return
        }
        guard target.allowsTextCapture,
              NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier else {
            showInsertionStatus("Original field is not focused — Enter skipped")
            completion?()
            return
        }

        performAtTarget(target, action: { [weak self] in
            guard let self,
                  target.identifier == self.textInsertionTargetID,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier,
                  target.canSendEnter else { return false }
            self.pressEnter(processIdentifier: target.processIdentifier)
            return true
        }) { [weak self] sent in
            if !sent, let self, target.identifier == self.textInsertionTargetID {
                self.showInsertionStatus("Original field is not focused — Enter skipped")
            }
            completion?()
        }
    }

    private func cancelRecordingInitializationTimer() {
        recordingInitializationTimer?.cancel()
        recordingInitializationTimer = nil
    }

    private func scheduleReadyStatusReset(after delay: TimeInterval, matching statuses: Set<String>? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            if let statuses, !statuses.contains(self.statusText) {
                return
            }
            self.statusText = localizedCatalogString("Ready")
        }
    }
}

/// A dictation that uses original-field insertion, and the field focused
/// when it started (nil when none could be kept). Held only while the
/// dictation is transcribed; the field's text never enters requests or
/// history.
struct TextInsertionPlan {
    let target: AppTextInsertionTarget?
}

private extension ShortcutBinding {
    func primaryInputOverlapsForCancellation(with other: ShortcutBinding) -> Bool {
        if kind == other.kind {
            switch kind {
            case .disabled:
                return false
            case .key, .modifierKey:
                return keyCode == other.keyCode
            }
        }

        if kind == .modifierKey,
           other.kind == .key,
           let modifier = Self.logicalModifier(forKeyCode: keyCode) {
            return other.modifiers.contains(modifier)
        }

        if kind == .key,
           other.kind == .modifierKey,
           let modifier = Self.logicalModifier(forKeyCode: other.keyCode) {
            return modifiers.contains(modifier)
        }

        return false
    }

    func isActiveForCancellationConflict(
        pressedModifierKeyCodes: Set<UInt16>,
        permittedAdditionalExactMatchModifiers: ShortcutModifiers
    ) -> Bool {
        let currentModifiers = Self.modifiers(for: pressedModifierKeyCodes)
        guard currentModifiers.isSuperset(of: modifiers) else {
            return false
        }

        if let exactModifierKeyCodes,
           !Self.exactModifierKeyCodesMatch(
            pressedModifierKeyCodes,
            exactModifierKeyCodes: exactModifierKeyCodes,
            permittedAdditionalExactMatchModifiers: permittedAdditionalExactMatchModifiers
           ) {
            return false
        }

        switch kind {
        case .disabled:
            return false
        case .key:
            return true
        case .modifierKey:
            return pressedModifierKeyCodes.contains(keyCode)
        }
    }
}
