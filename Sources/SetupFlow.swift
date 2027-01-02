import Foundation
import UserNotifications

enum SetupFlow {
    enum ProcessingLocation: Equatable, Codable {
        case recordOnly
        case onThisMac
        case apiProvider
    }

    enum LocalModel: Equatable, Codable {
        case appleSpeech
        case nativeWhisper
        case localAIModel(id: String)
        /// What someone set up long ago still uses. Offered only to them, so
        /// running setup again doesn't replace it.
        case legacyMlxWhisper(modelID: String)

        static let `default`: LocalModel = .appleSpeech
    }

    enum ProcessingPreset: Equatable {
        case recordOnly
        case localAppleSpeech
        case localNativeWhisper
        case localAIModel(id: String)
        case legacyMlxWhisper(modelID: String)
        case apiStandard
    }

    enum Permission: String, Hashable, CaseIterable, Codable {
        case microphone
        case accessibility
        case speechRecognition
        case screenRecording
    }

    /// Setup's screens in order (#1029). Each asks one thing; the ones that
    /// don't apply to what was chosen are left out (`steps(in:)`). Saved by
    /// name, so a step added later doesn't change what saved progress means.
    enum Step: String, CaseIterable, Codable {
        case welcome
        case transcribe
        /// The key for "My API key".
        case apiKey
        /// A model that isn't on this Mac yet is downloading.
        case download
        /// Microphone, and Speech Recognition for Apple Speech.
        case microphone
        /// Screen & System Audio Recording: the other side's voice.
        case macAudio
        /// Accessibility: pasting where the person types.
        case paste
        case calendar
        /// Notifications before meetings, once a calendar is connected.
        case reminders
        case sync
        case shortcut
        case ready

        /// The dot a screen counts under: one that belongs to the screen
        /// before it shares that screen's dot.
        fileprivate var dot: Step {
            switch self {
            case .apiKey, .download: return .transcribe
            case .macAudio: return .microphone
            case .reminders: return .calendar
            default: return self
            }
        }

        fileprivate var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    }

    /// What was chosen and what this Mac allows right now: everything that
    /// decides which steps show and which can be passed.
    struct Situation: Equatable {
        var processingLocation: ProcessingLocation?
        /// The model chosen, also while it isn't downloaded yet.
        var localModel = LocalModel.default
        var recordOnlySource: AudioRecordingSource?
        /// The chosen model can transcribe now. Until then Apple Speech does.
        var isModelReady = true
        /// The chosen model's download was started here, and isn't stopped.
        var showsDownload = false
        var isAPIKeyValidated = false
        var isValidatingKey = false
        var granted: Set<Permission> = []
        /// Denied, or restricted: only System Settings can change them.
        var refused: Set<Permission> = []
        /// Refused ones the person chose to go on without.
        var waived: Set<Permission> = []
        var isCalendarConnected = false
        var isSyncAvailable = false
        var isTurningOnSync = false
        var hasRecordingShortcut = true
        var isCapturingShortcut = false

        /// What transcribes now: Apple Speech while a model downloads.
        var preset: ProcessingPreset? {
            guard let chosen = processingPreset(location: processingLocation, localModel: localModel) else {
                return nil
            }
            switch chosen {
            case .localNativeWhisper, .localAIModel:
                return isModelReady ? chosen : .localAppleSpeech
            case .recordOnly, .localAppleSpeech, .legacyMlxWhisper, .apiStandard:
                return chosen
            }
        }

        var requiredPermissions: Set<Permission> {
            guard let preset else { return [] }
            return SetupFlow.requiredPermissions(for: preset, audioSource: recordOnlySource ?? .microphone)
        }

        /// Asked for on the microphone step.
        var microphoneStepPermissions: Set<Permission> {
            requiredPermissions.intersection([.microphone, .speechRecognition])
        }

        var missingPermissions: Set<Permission> {
            requiredPermissions.subtracting(granted)
        }

        fileprivate var hasRequiredAudioSource: Bool {
            guard let preset else { return false }
            return SetupFlow.hasRequiredAudioSource(for: preset, recordOnlySource: recordOnlySource)
        }
    }

    static func steps(in situation: Situation) -> [Step] {
        Step.allCases.filter { step in
            switch step {
            case .apiKey:
                return situation.processingLocation == .apiProvider
            case .download:
                return situation.showsDownload
            case .microphone:
                return !situation.microphoneStepPermissions.isEmpty
            case .reminders:
                return situation.isCalendarConnected
            case .sync:
                return situation.isSyncAvailable
            case .welcome, .transcribe, .macAudio, .paste, .calendar, .shortcut, .ready:
                return true
            }
        }
    }

    /// By order, not by position: the step on screen may have just left the
    /// list, such as a download that finished.
    static func step(after step: Step, in situation: Situation) -> Step? {
        steps(in: situation).first { $0.rank > step.rank }
    }

    static func step(before step: Step, in situation: Situation) -> Step? {
        steps(in: situation).last { $0.rank < step.rank }
    }

    /// The dots, and which of them is the step on screen.
    static func dots(at step: Step, in situation: Situation) -> (index: Int, count: Int) {
        var dots: [Step] = []
        for dot in steps(in: situation).map(\.dot) where dots.last != dot {
            dots.append(dot)
        }
        return (dots.firstIndex(of: step.dot) ?? 0, dots.count)
    }

    /// Whether the step can be left forward. An optional step always can.
    static func canContinue(from step: Step, in situation: Situation) -> Bool {
        switch step {
        case .welcome, .download, .paste, .calendar, .reminders:
            return true
        case .transcribe:
            return situation.preset != nil && situation.hasRequiredAudioSource
        case .apiKey:
            return situation.isAPIKeyValidated && !situation.isValidatingKey
        case .microphone:
            return situation.microphoneStepPermissions
                .isSubset(of: situation.granted.union(situation.waived))
        case .macAudio:
            // Recording system audio can't work without it: no way around.
            return !situation.missingPermissions.contains(.screenRecording)
        case .sync:
            return !situation.isTurningOnSync
        case .shortcut:
            return !situation.isCapturingShortcut && situation.hasRecordingShortcut
        case .ready:
            return blockedStep(in: situation) == nil
        }
    }

    /// "Later", for a step that turns something on.
    static func canSkip(_ step: Step, in situation: Situation) -> Bool {
        switch step {
        case .macAudio:
            return !situation.requiredPermissions.contains(.screenRecording)
        case .paste, .calendar, .reminders, .sync:
            return true
        case .welcome, .transcribe, .apiKey, .download, .microphone, .shortcut, .ready:
            return false
        }
    }

    /// Only when everything still missing on the microphone step was
    /// refused: this screen can't ask again, so it offers a way on. One not
    /// asked for yet goes through Allow first.
    static func canContinueWithoutPermission(in situation: Situation) -> Bool {
        let missing = situation.microphoneStepPermissions.subtracting(situation.granted)
        return !missing.isEmpty && missing.isSubset(of: situation.refused)
    }

    /// The step to go back to before setup can finish: a choice that is
    /// missing, or a permission taken back meanwhile.
    static func blockedStep(in situation: Situation) -> Step? {
        [Step.transcribe, .microphone, .macAudio].first { !canContinue(from: $0, in: situation) }
    }

    static func processingPreset(
        location: ProcessingLocation?,
        localModel: LocalModel
    ) -> ProcessingPreset? {
        switch location {
        case .recordOnly:
            return .recordOnly
        case .onThisMac:
            switch localModel {
            case .appleSpeech:
                return .localAppleSpeech
            case .nativeWhisper:
                return .localNativeWhisper
            case .localAIModel(let id):
                return .localAIModel(id: id)
            case .legacyMlxWhisper(let modelID):
                return .legacyMlxWhisper(modelID: modelID)
            }
        case .apiProvider:
            return .apiStandard
        case nil:
            return nil
        }
    }

    /// The choice that means `preset`, the reverse of `processingPreset`.
    static func choice(for preset: ProcessingPreset) -> Choice {
        switch preset {
        case .recordOnly: return Choice(location: .recordOnly)
        case .localAppleSpeech: return Choice(location: .onThisMac)
        case .localNativeWhisper: return Choice(location: .onThisMac, localModel: .nativeWhisper)
        case .localAIModel(let id): return Choice(location: .onThisMac, localModel: .localAIModel(id: id))
        case .legacyMlxWhisper(let modelID):
            return Choice(location: .onThisMac, localModel: .legacyMlxWhisper(modelID: modelID))
        case .apiStandard: return Choice(location: .apiProvider)
        }
    }

    /// How to transcribe, as the list offers it.
    struct Choice: Equatable {
        var location: ProcessingLocation?
        var localModel = LocalModel.default

        /// The model counts only for a choice on this Mac.
        static func == (a: Choice, b: Choice) -> Bool {
            a.preset == b.preset
        }

        var preset: ProcessingPreset? {
            processingPreset(location: location, localModel: localModel)
        }
    }

    static func hasRequiredAudioSource(
        for preset: ProcessingPreset,
        recordOnlySource: AudioRecordingSource?
    ) -> Bool {
        preset != .recordOnly || recordOnlySource != nil
    }

    static func requiredPermissions(
        for preset: ProcessingPreset,
        audioSource: AudioRecordingSource = .microphone
    ) -> Set<Permission> {
        switch preset {
        case .recordOnly:
            var permissions: Set<Permission> = []
            if audioSource.requiresMicrophonePermission {
                permissions.insert(.microphone)
            }
            if audioSource.requiresSystemAudioPermission {
                permissions.insert(.screenRecording)
            }
            return permissions
        case .localNativeWhisper, .localAIModel, .legacyMlxWhisper, .apiStandard:
            return [.microphone]
        case .localAppleSpeech:
            return [.microphone, .speechRecognition]
        }
    }

    static func canContinuePermissions(
        for preset: ProcessingPreset,
        recordOnlySource: AudioRecordingSource?,
        grantedPermissions: Set<Permission>
    ) -> Bool {
        guard hasRequiredAudioSource(for: preset, recordOnlySource: recordOnlySource) else {
            return false
        }
        return requiredPermissions(for: preset, audioSource: recordOnlySource ?? .microphone)
            .isSubset(of: grantedPermissions)
    }

    /// Choices made in setup, kept for the relaunch that granting Screen
    /// Recording causes: macOS quits and reopens Quill, and setup then picks
    /// up where it stopped, once (#516). Holds only choices, never the API
    /// key: that is already in the Keychain, and a key is validated again if
    /// the user goes back to it.
    struct SavedProgress: Codable, Equatable {
        var step: Step
        var processingLocation: ProcessingLocation?
        var localModel: LocalModel
        var recordOnlyAudioSourceID: String?
        /// Refused permissions the person went on without.
        var waivedPermissions: [Permission]?
        /// The model that takes over when its download finishes; the
        /// relaunch ends the download, so setup starts it again. Nil once it
        /// was stopped.
        var downloadingModel: LocalModel?
        /// Pasting was asked for, and waits for Accessibility.
        var wantsPaste: Bool?
        var savedAt: Date

        init(
            step: Step,
            processingLocation: ProcessingLocation?,
            localModel: LocalModel,
            recordOnlyAudioSourceID: String?,
            waivedPermissions: [Permission]? = nil,
            downloadingModel: LocalModel? = nil,
            wantsPaste: Bool? = nil,
            savedAt: Date
        ) {
            self.step = step
            self.processingLocation = processingLocation
            self.localModel = localModel
            self.recordOnlyAudioSourceID = recordOnlyAudioSourceID
            self.waivedPermissions = waivedPermissions
            self.downloadingModel = downloadingModel
            self.wantsPaste = wantsPaste
            self.savedAt = savedAt
        }

        /// Quill 1.9.1 and earlier saved the step as a number in a flow of
        /// six steps, reached only on Permissions, the one that relaunches
        /// Quill. Its sync and AI tools choices weren't applied yet; they are
        /// asked again or left to Settings, so they aren't read.
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            if let number = try? values.decode(Int.self, forKey: .step) {
                switch number {
                case ...0: step = .welcome
                case 1: step = .transcribe
                default: step = .macAudio
                }
            } else {
                step = try values.decode(Step.self, forKey: .step)
            }
            processingLocation = try values.decodeIfPresent(ProcessingLocation.self, forKey: .processingLocation)
            localModel = try values.decode(LocalModel.self, forKey: .localModel)
            recordOnlyAudioSourceID = try values.decodeIfPresent(String.self, forKey: .recordOnlyAudioSourceID)
            waivedPermissions = try values.decodeIfPresent([Permission].self, forKey: .waivedPermissions)
            downloadingModel = try values.decodeIfPresent(LocalModel.self, forKey: .downloadingModel)
            wantsPaste = try values.decodeIfPresent(Bool.self, forKey: .wantsPaste)
            savedAt = try values.decode(Date.self, forKey: .savedAt)
        }

        /// The relaunch follows the grant within minutes. Older progress
        /// means the user chose Later or never granted it, and their
        /// choices may have changed since.
        static let maxAge: TimeInterval = 30 * 60

        func isRecent(now: Date) -> Bool {
            let age = now.timeIntervalSince(savedAt)
            return age >= 0 && age <= Self.maxAge
        }

        var recordOnlyAudioSource: AudioRecordingSource? {
            AudioRecordingSource.allCases.first { $0.id == recordOnlyAudioSourceID }
        }
    }

    static let savedProgressKey = "setup_saved_progress"

    static func loadSavedProgress(from defaults: UserDefaults) -> SavedProgress? {
        guard let data = defaults.data(forKey: savedProgressKey) else { return nil }
        return try? JSONDecoder().decode(SavedProgress.self, from: data)
    }

    static func saveProgress(_ progress: SavedProgress, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        defaults.set(data, forKey: savedProgressKey)
    }

    static func clearSavedProgress(in defaults: UserDefaults) {
        defaults.removeObject(forKey: savedProgressKey)
    }

    /// Set while someone who had finished setup runs it again: quitting in
    /// the middle must not make the next launch treat them as new.
    static let rerunKey = "setup_is_rerun"

    /// The step to reopen at: the saved one, unless an earlier step can't
    /// be passed any more, such as a permission that was taken back. How to
    /// transcribe was passed and applied just before the relaunch, so its
    /// key and its download aren't asked about again: a key check or a
    /// model's state may still be loading.
    static func resumeStep(savedStep: Step, in situation: Situation) -> Step {
        for step in steps(in: situation) {
            if step.rank >= savedStep.rank { return step }
            if step != .apiKey, step != .download, !canContinue(from: step, in: situation) { return step }
        }
        return .ready
    }

    static func isNotificationAuthorizationGranted(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional
    }

    static func notificationPermissionActionTitle(for status: UNAuthorizationStatus) -> String {
        status == .denied ? String(localized: "Open Settings") : String(localized: "Allow Notifications")
    }
}
