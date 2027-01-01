#if QUILL_DESIGN_SHOTS
import AppKit
import Foundation
import QuillAITextCore
import QuillAudioFormatCore
import QuillNoteCore
import QuillNoteSyncCore
import QuillProviderCore
import QuillSummaryFormatCore
import QuillUserIssueCore

/// Development-only screenshots of the note window (#697). Compiled only
/// into the shots build (`QUILL_DESIGN_SHOTS`, set by the Makefile for the
/// `bundleIdentifier` bundle), and active only when launched with
/// `-QuillDesignScene <name>`; any other launch of that build quits. The
/// scene runs on a fresh store in a temporary folder with invented Korean
/// notes; sync, calendar, updates, shortcuts, and model downloads never
/// start, and no key is read from or written to the Keychain.
enum DesignSceneFixture {
    static let bundleIdentifier = "com.woosublee.quill.shots"
    static let browserStateNotification = Notification.Name("QuillDesignSceneBrowserState")

    enum Scene: String, CaseIterable {
        case noRecordings
        case noSelection
        case noSearchResults
        case emptyTranscript
        case nothingToCleanUp
        case postProcessingWarning
        case bothNotices
        case retranscribeCompare
        /// The same comparison with a transcript long enough to scroll.
        case retranscribeCompareLong
        /// An edited summary next to a newly made one (#982).
        case summaryCompare
        case toolbar
        case metaLine
        /// A note's Summary tab with every section, an edited marker, and a
        /// done action item (#736 step 9).
        case summary
        /// A Hebrew title wider than the field, to check it opens at its
        /// first words (#866).
        case rightToLeftTitle
        /// A note with speaker labels (#190), and its states: several turns
        /// being chosen, the Edit Speakers sheet, one speaker being split,
        /// a speaker being named, and labels hidden.
        case speakers, speakersSelecting, speakersManage, speakersDivide, speakersRename, speakersHidden
        /// That note after a retranscription (#985): one its speakers move
        /// to, and one too different to keep them.
        case speakersCompare, speakersCompareDropped

        /// One step of setup (#1029): `-QuillDesignSetupStep <name>`, a
        /// `SetupPicture` case, and `-QuillDesignAppearance dark`.
        case setup
        /// The model popover, on the tab `-QuillDesignModelTab` names.
        case models

        var showsSpeakers: Bool { rawValue.hasPrefix("speakers") }
    }

    struct BrowserState {
        var clearsSelection = false
        var searchQuery: String?
        var showsModels = false
    }

    static let active: Scene? = {
        guard Bundle.main.bundleIdentifier == bundleIdentifier else { return nil }
        return argument("-QuillDesignScene").flatMap(Scene.init(rawValue:))
    }()

    static let modelTab = active == .models
        ? argument("-QuillDesignModelTab").flatMap(ModelFeatureTab.init(rawValue:)) : nil

    private static func argument(_ name: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }

    /// The windows are drawn into files instead of shown.
    static let isSnapshot = active != nil && argument("-QuillDesignSnapshot") != nil

    /// One fixed folder, emptied at each launch, so a run that was killed
    /// before it could clean up leaves nothing behind for long.
    private static let rootDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("QuillDesignScene", isDirectory: true)
    private static let audioFileName = "design-scene-tone.wav"
    private static var focusedNoteID: UUID?
    private static var candidateTranscript: String?
    private static var candidateSummary: MeetingSummaryEnvelope?
    /// The browser state of the scene being shown, kept until the note
    /// window reads it, in case its view appears after the notification.
    private static var pendingBrowserState: BrowserState?

    /// Resets the scene's settings and folder and returns its temporary
    /// dependencies; call it once, at launch. A shots build launched without
    /// a known scene quits instead of starting as a full app.
    static func makeAppStateDependencies() -> AppStateDependencies {
        guard let scene = active else {
            let names = Scene.allCases.map(\.rawValue).joined(separator: ", ")
            FileHandle.standardError.write(Data("Quill Shots needs -QuillDesignScene <name>: \(names)\n".utf8))
            exit(64)
        }
        // Each scene starts from the same settings: what the app wrote in an
        // earlier run is cleared, and the scene's choices are registered,
        // as a set-up user's (with meeting summaries on).
        UserDefaults.standard.removePersistentDomain(forName: bundleIdentifier)
        UserDefaults.standard.register(defaults: [
            "hasCompletedSetup": true,
            "meeting_summary_settings_initialized": true,
            "app_appearance": "light",
            ConnectionsChoices.seenStorageKey: true,
            "transcription_enabled": true
        ])
        try? FileManager.default.removeItem(at: rootDirectory)
        let layout = AppStateStorageLayout(rootDirectory: rootDirectory)
        try? FileManager.default.createDirectory(at: layout.audioDirectory, withIntermediateDirectories: true)
        seed(scene, layout: layout)
        var dependencies = AppStateDependencies.live
        dependencies.storageLayout = layout
        dependencies.credentialStorageLayout = CredentialStorageLayout(
            directory: rootDirectory,
            secrets: UnavailableCredentialSecretStore()
        )
        return dependencies
    }

    /// Opens the scene's note, and its comparison, search, or empty
    /// selection, once the window shows the loaded list.
    @MainActor
    static func present(_ scene: Scene, in appState: AppState) {
        saveSnapshotsIfAsked()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            MainActor.assumeIsolated {
                appState.applyDesignScene(
                    transcriptionCandidate: candidateTranscript, summaryCandidate: candidateSummary, noteID: focusedNoteID
                )
                if let id = focusedNoteID {
                    appState.openNoteInBrowser(id: id)
                }
                var state = BrowserState()
                switch scene {
                case .noSelection: state.clearsSelection = true
                case .noSearchResults: state.searchQuery = "출장 정산"
                case .models: state.showsModels = true
                default: break
                }
                if state.clearsSelection || state.searchQuery != nil || state.showsModels {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        pendingBrowserState = state
                        NotificationCenter.default.post(name: browserStateNotification, object: state)
                    }
                }
            }
        }
    }

    /// The browser state still waiting for the note window, once.
    static func takePendingBrowserState() -> BrowserState? {
        defer { pendingBrowserState = nil }
        return pendingBrowserState
    }

    /// With `-QuillDesignSnapshot <path prefix>`, draws each window into a
    /// PNG and quits, for a Mac whose screen is locked. Glass and materials
    /// don't draw this way.
    @MainActor
    static func saveSnapshotsIfAsked() {
        guard let prefix = argument("-QuillDesignSnapshot") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated {
                var isSaved = true
                for (number, window) in NSApp.windows.filter({ $0.isVisible && $0.frame.height > 90 }).enumerated() {
                    guard let view = window.contentView?.superview ?? window.contentView,
                          let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                    view.cacheDisplay(in: view.bounds, to: image)
                    do {
                        guard let data = image.representation(using: .png, properties: [:]) else {
                            isSaved = false
                            continue
                        }
                        try data.write(to: URL(fileURLWithPath: "\(prefix)-\(number).png"))
                    } catch { isSaved = false }
                }
                // Asking to quit would wait here for the app's own checks.
                removeTemporaryFiles()
                exit(isSaved ? 0 : 1)
            }
        }
    }

    // MARK: Setup

    /// A step of setup, or another state of one.
    enum SetupPicture: String, CaseIterable {
        case welcome, transcribe, transcribeRecordOnly, apiKey, download
        case microphone, microphoneAllowed, microphoneRefused
        case macAudio, macAudioAllowed, macAudioRequired, paste
        case calendar, calendarRefused, reminders, sync, syncDrive, shortcut, ready
        /// The longest text the sync step can have: what goes up, and why the
        /// other place can't be chosen yet.
        case syncUpload, syncUploadDrive, syncBlocked, syncBlockedDrive
        /// Four keys, and five with sides, the longest a card can hold.
        case shortcutLong, shortcutLongest
        /// Accessibility granted with pasting still off.
        case pasteOff

        var step: SetupFlow.Step {
            switch self {
            case .welcome: return .welcome
            case .transcribe, .transcribeRecordOnly: return .transcribe
            case .apiKey: return .apiKey
            case .download: return .download
            case .microphone, .microphoneAllowed, .microphoneRefused: return .microphone
            case .macAudio, .macAudioAllowed, .macAudioRequired: return .macAudio
            case .paste, .pasteOff: return .paste
            case .calendar, .calendarRefused: return .calendar
            case .reminders: return .reminders
            case .sync, .syncDrive, .syncUpload, .syncUploadDrive, .syncBlocked, .syncBlockedDrive: return .sync
            case .shortcut, .shortcutLong, .shortcutLongest: return .shortcut
            case .ready: return .ready
            }
        }
    }

    /// `-QuillDesignMinimumSize` draws the smallest window setup allows.
    static let usesMinimumSize = ProcessInfo.processInfo.arguments.contains("-QuillDesignMinimumSize")

    static var setupAppearance: NSAppearance? {
        NSAppearance(named: argument("-QuillDesignAppearance") == "dark" ? .darkAqua : .aqua)
    }

    /// The step on invented answers. Its system reads nothing from this Mac
    /// and does nothing: no permission is asked for, and the Keychain,
    /// iCloud, and Google are never reached.
    @MainActor
    static func setupView(in appState: AppState) -> SetupView {
        let picture = argument("-QuillDesignSetupStep").flatMap(SetupPicture.init(rawValue:)) ?? .welcome
        let suiteName = bundleIdentifier + ".setup"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        if picture == .ready { defaults.set(true, forKey: NoteSyncController.enabledKey) }
        // Blocked: sync ran in the other place, with recordings only there.
        if picture == .syncBlocked { NoteSyncDestinationPreference.set(.googleDrive, defaults) }
        let sync = SyncTurnOnModel(
            controller: NoteSyncController(
                defaults: defaults, unavailableReason: nil,
                createZone: { throw NoteSyncTurnOnFailure.unreachable }, makeEngine: { _ in nil }
            ),
            defaults: defaults,
            signInToDrive: { throw CancellationError() }
        )
        let permission: SetupSystem.PermissionStatus = switch picture {
        case .microphone: .notAsked
        case .microphoneRefused: .refused
        default: .granted
        }
        let isConnected = picture == .reminders || picture == .ready
        let system = SetupSystem(
            microphone: { permission },
            speechRecognition: { picture == .microphoneAllowed ? .notAsked : permission },
            hasScreenRecording: { picture == .macAudioAllowed || picture == .ready },
            hasAccessibility: { picture == .pasteOff },
            refresh: {},
            requestMicrophone: { _ in },
            requestSpeechRecognition: {},
            requestScreenRecording: {},
            requestAccessibility: {},
            notificationStatus: { picture == .ready ? .authorized : .notDetermined },
            requestNotifications: { false },
            openNotificationSettings: {},
            isPasteOn: { false },
            turnOnPaste: {},
            calendar: { picture == .calendarRefused ? .needsAccess : isConnected ? .connected(needsSelection: false) : .notConnected },
            isCalendarInUse: { isConnected },
            refreshCalendar: {},
            connectCalendar: { _ in },
            askForCalendarAgain: { _ in },
            chooseCalendars: {},
            areRemindersOn: { picture == .ready },
            turnOnReminders: {},
            download: { model in
                switch model {
                case .appleSpeech, .legacyMlxWhisper:
                    return SetupModelDownload(state: .ready)
                case .nativeWhisper:
                    let total = NativeWhisperModelCatalog.recommended.approximateBytes
                    return picture == .download
                        ? SetupModelDownload(state: .downloading, downloadedBytes: total * 42 / 100 + 1, totalBytes: total)
                        : SetupModelDownload(state: .notDownloaded, totalBytes: total)
                case .localAIModel(let id):
                    return SetupModelDownload(state: .notDownloaded, totalBytes: LocalAIModelCatalog.model(id: id)?.approximateBytes ?? 0)
                }
            },
            startDownload: { _ in },
            stopDownload: { _ in },
            checkAPIKey: { _, _ in .rateLimited },
            applyPreset: { _ in },
            forgetPendingModel: {},
            pendingModel: { nil },
            switchToModel: { _ in },
            isTerminating: { false },
            presetInUse: { .localAppleSpeech },
            audioSourceInUse: { .microphone },
            selectAudioSource: { _ in },
            sync: sync,
            signedInDriveEmail: { nil },
            progressDefaults: defaults
        )
        let controller = SetupController(appState: appState, isRerun: false, system: system)
        switch picture {
        case .transcribeRecordOnly:
            controller.processingLocation = .recordOnly
            controller.recordOnlyAudioSource = .microphoneAndSystemAudio
        case .macAudioRequired:
            controller.processingLocation = .recordOnly
            controller.recordOnlyAudioSource = .systemAudio
        case .shortcutLong, .shortcutLongest:
            // Only this build's own settings, cleared at each launch.
            let space = { (modifiers: ShortcutModifiers, exact: Set<UInt16>?) in
                ShortcutBinding(
                    keyCode: 49, keyDisplay: "Space", modifiers: modifiers, kind: .key, preset: nil, exactModifierKeyCodes: exact
                )
            }
            _ = appState.setShortcut(space([.command, .control, .shift], nil), for: .toggle)
            if picture == .shortcutLongest {
                _ = appState.setShortcut(space([.command, .control, .option, .shift], [54, 62, 61, 60]), for: .hold)
            }
        case .apiKey:
            controller.processingLocation = .apiProvider
            controller.apiKeyInput = "synthetic-synthetic-synthetic"
        case .download:
            controller.localModel = .nativeWhisper
        case .sync, .syncDrive:
            sync.startChoosing(on: picture == .syncDrive ? .googleDrive : .iCloud)
        case .syncUpload, .syncUploadDrive, .syncBlocked, .syncBlockedDrive:
            sync.startChoosing(on: picture == .syncUploadDrive || picture == .syncBlockedDrive ? .googleDrive : .iCloud)
            sync.showForPicture(
                noteCount: 12_345, audioBytes: 123_456_789_012,
                recordingsOnlyInPlace: picture == .syncBlocked || picture == .syncBlockedDrive ? 3 : 0
            )
        default:
            break
        }
        controller.showForPicture(picture.step, notificationStatus: picture == .ready ? .authorized : .notDetermined)
        return SetupView(controller: controller)
    }

    static func removeTemporaryFiles() {
        guard let active else { return }
        if active == .setup { UserDefaults.standard.removePersistentDomain(forName: bundleIdentifier + ".setup") }
        try? FileManager.default.removeItem(at: rootDirectory)
    }

    // MARK: Synthetic notes

    private static let weeklyTranscript = """
    이번 주에는 노트 화면 정리 작업을 마무리하기로 했어요. 목록 폭은 그대로 두고, 위쪽 도구 막대만 조금 줄이기로 했습니다.

    다음 회의 전까지 시안을 두 가지 준비해 오기로 했고, 색상은 지금 쓰는 토큰을 그대로 쓰기로 했어요. 접근성 대비는 따로 한 번 더 확인하기로 했습니다.
    """

    private static let weeklyRetranscript = """
    이번 주에는 노트 화면 정리 작업을 마무리하기로 했어요. 목록 너비는 그대로 두고, 위쪽 도구 막대만 조금 줄이기로 했습니다.

    다음 회의 전까지 시안 두 가지를 준비해 오기로 했고, 색상은 지금 쓰는 디자인 토큰을 그대로 쓰기로 했어요. 접근성 대비는 따로 한 번 더 확인하기로 했습니다.
    """

    private static let interviewTranscript = """
    오늘 인터뷰에서는 녹음을 시작하는 방법이 가장 많이 나왔어요. 처음 쓰는 분들은 메뉴 막대 아이콘을 잘 찾지 못했고, 단축키를 알려 드리자 바로 익숙해졌습니다.

    요약은 회의가 끝나고 바로 보고 싶다는 의견이 많았어요.
    """

    private static let studyTranscript = """
    스터디 모임은 다음 달부터 격주 목요일 저녁으로 옮기기로 했어요. 장소는 지금처럼 온라인으로 하고, 발표 순서는 이름 가나다순으로 정했습니다.
    """

    private static let lunchTranscript = "점심은 근처 국숫집으로 가기로 했어요. 열두 시 반에 일 층에서 만나요."

    private static let speakerTurns: [(speaker: Int, text: String)] = [
        (0, "그럼 시작할게요. 오늘은 출시 일정이랑 QA 범위, 두 가지만 정하면 될 것 같아요."),
        (1, "QA는 이번 주 금요일까지 끝낼 수 있어요. 다만 iPad 쪽은 아직 손을 못 댔어요."),
        (2, "iPad는 제가 볼게요."),
        (0, "좋아요. 그러면 출시는 다음 주 수요일로 잡고, 문제가 생기면 월요일에 다시 이야기해요. 혹시 그 전에 확인해야 할 것이 더 있으면 지금 말씀해 주세요. 없으면 다음 안건으로 넘어갈게요."),
        (1, "네, 알겠습니다."),
        (2, "온보딩 문구도 그때 같이 확인하면 좋겠어요."),
    ]
    private static let speakerTranscript = speakerTurns.map(\.text).joined(separator: " ")

    private static func seedSpeakers(_ id: UUID, layout: AppStateStorageLayout, isHidden: Bool) {
        var segments: [SpeakerTimeline.Segment] = []
        var words: [SpeakerTimeline.Word] = []
        var time = 0.5
        for turn in speakerTurns {
            let start = time
            for word in turn.text.split(separator: " ") {
                words.append(.init(text: String(word), start: time, end: time + 0.35))
                time += 0.4
            }
            segments.append(.init(start: start, end: time, speaker: turn.speaker))
        }
        guard case .labels(var labels) = NoteSpeakerLabels.make(
            transcript: speakerTranscript, timeline: .init(duration: time, segments: segments, words: words))
        else { return }
        labels.rename(1, to: "민지")
        labels.rename(2, to: "준호")
        labels.isHidden = isHidden
        try? SpeakerLabelStore(
            directory: layout.speakerLabelsDirectory.appendingPathComponent(SpeakerLabelController.notesFolderName)
        ).save(.init(labels: labels, at: Date()), for: id)
    }

    private static func seed(_ scene: Scene, layout: AppStateStorageLayout) {
        if scene == .noRecordings || scene == .setup { return }
        let store = PipelineHistoryStore(storeURL: layout.historyStoreURL)
        let now = Date()
        var notes: [PipelineHistoryItem] = [
            note(title: "점심 약속", transcript: lunchTranscript, minutesAgo: 60 * 26),
            note(title: "스터디 일정 조율", transcript: studyTranscript, minutesAgo: 60 * 8),
            note(title: "사용자 인터뷰 메모", transcript: interviewTranscript, minutesAgo: 60 * 3)
        ]
        var focused: PipelineHistoryItem?
        switch scene {
        case .noRecordings, .setup:
            return
        case .noSelection, .noSearchResults:
            notes.append(note(title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true))
        case .models:
            focused = note(title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true)
        case .emptyTranscript:
            focused = note(title: "짧은 메모", transcript: "", minutesAgo: 10, hasAudio: true)
        case .nothingToCleanUp:
            focused = note(
                title: "주간 제품 회의",
                transcript: weeklyTranscript,
                minutesAgo: 25,
                hasAudio: true,
                issue: PostProcessingError.emptyOutput.userIssueRecord(providerHost: nil, modelID: "design-scene-model"),
                outcome: .failed(reason: "empty-output")
            )
        case .postProcessingWarning, .bothNotices:
            focused = note(
                title: "주간 제품 회의",
                transcript: weeklyTranscript,
                minutesAgo: 25,
                hasAudio: true,
                issue: PostProcessingError.requestTimedOut(60, modelID: "design-scene-model")
                    .userIssueRecord(providerHost: nil, modelID: "design-scene-model"),
                outcome: .failed(reason: "request-timed-out")
            )
        case .retranscribeCompare:
            focused = note(title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true)
            candidateTranscript = weeklyRetranscript
        case .retranscribeCompareLong:
            let long = { (text: String) in Array(repeating: text, count: 12).joined(separator: "\n\n") }
            focused = note(title: "주간 제품 회의", transcript: long(weeklyTranscript), minutesAgo: 25, hasAudio: true)
            candidateTranscript = long(weeklyRetranscript)
        case .summaryCompare:
            let item = withSummary(note(
                title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true))
            focused = item
            candidateSummary = item.meetingSummary?.originalContent.map { content in
                var content = content
                content.overview.text = "이번 주에 노트 화면을 정리하고, 다음 회의에서 시안 두 가지를 함께 보기로 했어요."
                return MeetingSummaryEnvelope(
                    schemaVersion: MeetingSummaryEnvelope.currentSchemaVersion,
                    promptVersion: 1,
                    generatedAt: item.timestamp,
                    sourceFingerprint: MeetingSummaryWorkflow.availabilitySource(for: item).fingerprint,
                    modelID: "design-scene-model",
                    backendKind: .local,
                    content: content
                )
            }
        case .toolbar:
            focused = note(title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true)
        case .rightToLeftTitle:
            focused = note(
                title: "סיכום פגישת הצוות השבועית על תכנון המוצר והמשימות לרבעון הבא",
                transcript: weeklyTranscript,
                minutesAgo: 25
            )
        case .summary:
            focused = note(title: "주간 제품 회의", transcript: weeklyTranscript, minutesAgo: 25, hasAudio: true)
            focused = focused.map(withSummary)
        case .speakers, .speakersSelecting, .speakersManage, .speakersDivide, .speakersRename, .speakersHidden,
             .speakersCompare, .speakersCompareDropped:
            let item = withSummary(note(
                title: "주간 제품 회의", transcript: speakerTranscript, minutesAgo: 25, hasAudio: true))
            seedSpeakers(item.id, layout: layout, isHidden: scene == .speakersHidden)
            if scene == .speakersCompare {
                candidateTranscript = speakerTranscript
                    .replacingOccurrences(of: "QA 범위, 두 가지만", with: "QA 범위 두 개만")
                    .replacingOccurrences(of: "손을 못 댔어요", with: "시작을 못 했어요")
                    .replacingOccurrences(of: "온보딩 문구도", with: "온보딩 화면 문구도")
            } else if scene == .speakersCompareDropped {
                candidateTranscript = "A very short line."
            }
            focused = item
        case .metaLine:
            focused = note(
                title: "주간 제품 회의",
                transcript: weeklyTranscript,
                minutesAgo: 25,
                hasAudio: true,
                local: true,
                context: false,
                language: "ko"
            )
        }
        if let focused { notes.append(focused) }
        if notes.contains(where: { $0.audioFileName != nil }) {
            writeTone(to: layout.audioDirectory.appendingPathComponent(audioFileName))
        }
        for item in notes {
            _ = try? store.append(item, maxCount: Int.max)
        }
        if scene == .bothNotices, let focused {
            try? store.setUnchangedRetranscription(
                .matching(focused.displayedTranscript, at: now),
                id: focused.id
            )
        }
        focusedNoteID = focused?.id
    }

    /// The weekly meeting's summary, edited once, for the summary scene.
    private static func withSummary(_ item: PipelineHistoryItem) -> PipelineHistoryItem {
        let content = MeetingSummaryContent(
            overview: MeetingSummaryEvidenceText(
                text: "노트 화면 정리 작업을 이번 주에 마무리하고, 다음 회의 전까지 시안 두 가지를 준비하기로 했어요.",
                sourceQuotes: ["노트 화면 정리 작업을 마무리하기로 했어요"]
            ),
            keyPoints: [
                MeetingSummaryPoint(id: UUID(), text: "목록 폭은 그대로 두고 위쪽 도구 막대만 줄여요.", sourceQuote: "위쪽 도구 막대만 조금 줄이기로 했습니다"),
                MeetingSummaryPoint(id: UUID(), text: "색상은 지금 쓰는 토큰을 그대로 써요.", sourceQuote: nil)
            ],
            decisions: [
                MeetingSummaryPoint(id: UUID(), text: "접근성 대비는 따로 한 번 더 확인해요.", sourceQuote: nil)
            ],
            actionItems: [
                MeetingSummaryActionItem(id: UUID(), task: "시안 두 가지 준비", owner: "디자인", dueDate: "다음 회의 전", sourceQuote: "시안을 두 가지 준비해 오기로 했고", isCompleted: false),
                MeetingSummaryActionItem(id: UUID(), task: "토큰 목록 정리", owner: nil, dueDate: nil, sourceQuote: nil, isCompleted: true)
            ],
            openQuestions: [
                MeetingSummaryPoint(id: UUID(), text: "도구 막대를 얼마나 줄일까요?", sourceQuote: nil)
            ]
        )
        var original = content
        original.keyPoints.removeLast()
        return item.withMeetingSummary(MeetingSummaryEnvelope(
            schemaVersion: MeetingSummaryEnvelope.currentSchemaVersion,
            promptVersion: 1,
            generatedAt: item.timestamp,
            sourceFingerprint: MeetingSummaryWorkflow.availabilitySource(for: item).fingerprint,
            modelID: "design-scene-model",
            backendKind: .local,
            content: content,
            editedAt: item.timestamp,
            originalContent: original
        ))
    }

    private static func note(
        title: String,
        transcript: String,
        minutesAgo: Double,
        hasAudio: Bool = false,
        issue: QuillUserIssueRecord? = nil,
        outcome: AIProcessingOutcome = .succeeded,
        local: Bool = false,
        context: Bool = true,
        language: String = "auto"
    ) -> PipelineHistoryItem {
        let end = Date().addingTimeInterval(-minutesAgo * 60)
        let start = end.addingTimeInterval(-12 * 60)
        return PipelineHistoryItem(
            timestamp: end,
            recordingStartedAt: start,
            recordingEndedAt: end,
            rawTranscript: transcript,
            postProcessedTranscript: transcript,
            postProcessingPrompt: nil,
            contextSummary: "",
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "",
            postProcessingStatus: issue?.persistedStatus
                ?? (transcript.isEmpty
                    ? "Skipped macros and post-processing for empty raw transcript"
                    : "Post-processing succeeded"),
            aiProcessingOutcome: outcome.pipelineHistoryStatus,
            debugStatus: "",
            customVocabulary: "",
            audioFileName: hasAudio ? audioFileName : nil,
            usedLocalTranscription: local,
            usedContextCapture: context,
            usedPostProcessing: true,
            transcriptionLanguageCode: language,
            customTitle: title
        )
    }

    /// Twenty seconds of a quiet, slowly swelling 220 Hz tone, so the
    /// waveform has shape. Generated; never recorded.
    private static func writeTone(to url: URL) {
        let sampleRate = Double(CanonicalPCM16WAV.sampleRate)
        let frameCount = Int(sampleRate * 20)
        var samples = Data(capacity: frameCount * 2)
        for frame in 0..<frameCount {
            let time = Double(frame) / sampleRate
            let envelope = 0.15 + 0.35 * abs(sin(time * 1.3)) * abs(sin(time * 0.37 + 0.5))
            let value = Int16(clamping: Int(sin(2 * .pi * 220 * time) * envelope * Double(Int16.max)))
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        guard let header = try? CanonicalPCM16WAV.header(dataByteCount: UInt32(samples.count)) else { return }
        try? (header + samples).write(to: url)
    }
}
#endif
