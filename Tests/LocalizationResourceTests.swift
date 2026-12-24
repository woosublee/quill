import Foundation
import QuillUserIssueCore
import QuillNoteUI
import QuillProviderCore
import QuillNoteCore
import QuillNoteSyncCore

@main
struct LocalizationResourceTests {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        if CommandLine.arguments.count > 1 {
            guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--bundle" else {
                throw TestFailure("Usage: LocalizationResourceTests [--bundle <app-bundle>]")
            }
            try validateBundle(at: URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
            print("LocalizationResourceTests bundle validation passed")
            return
        }

        let catalogURL = root.appendingPathComponent("Resources/Localization/Localizable.xcstrings")
        let catalogData = try Data(contentsOf: catalogURL)
        let catalog = try JSONSerialization.jsonObject(with: catalogData) as! [String: Any]

        assert(catalog["sourceLanguage"] as? String == "en")
        let strings = catalog["strings"] as! [String: Any]
        assert(!strings.isEmpty)

        for (key, rawEntry) in strings {
            let entry = rawEntry as? [String: Any] ?? [:]
            guard entry["shouldTranslate"] as? Bool != false else { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            for language in ["en", "ko"] {
                let localization = localizations[language] as? [String: Any]
                let unit = localization?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String
                assert(value?.isEmpty == false, "Missing \(language) translation for \(key)")
            }
        }

        try testSharedIssueCopyKeysAreInTheCatalog(strings)
        try testSharedWorkStatusKeysAreInTheCatalog(strings)
        try testSharedSelectionKeysAreInTheCatalog(strings)
        try testSharedDeletionAndExportKeysAreInTheCatalog(strings)
        try testSharedAPIKeyCheckKeysAreInTheCatalog(strings)
        try testSharedComparisonKeysAreInTheCatalog(strings)
        try testSharedCloudConsentKeysAreInTheCatalog(strings)
        try testSharedAudioOffloadKeysAreInTheCatalog(strings)
        try testSharedICloudDeleteKeysAreInTheCatalog(strings)
        try testSharedEmptyStateKeysAreInTheCatalog(strings)
        try testSharedTranscriptNoticeKeysAreInTheCatalog(strings)
        try testSharedMetaTagKeysAreInTheCatalog(strings)
        try testSharedSummaryNoticeKeysAreInTheCatalog(strings)
        try testSettingsShortcutAndAppearanceTextIsKorean(strings)

        let continueKorean = try localizedValue(key: "Continue", language: "ko", root: root)
        let settingsKorean = try localizedValue(key: "Settings...", language: "ko", root: root)
        let startDictatingKorean = try localizedValue(key: "Start Dictating", language: "ko", root: root)
        assert(continueKorean == "계속")
        assert(settingsKorean == "설정...")
        assert(startDictatingKorean == "받아쓰기 시작")

        let onboardingKorean: [String: String] = [
            "Meet Quill": "Quill을 만나보세요",
            "Choose how Quill works": "Quill의 작동 방식을 선택하세요",
            "On this Mac": "이 Mac에서",
            "Allow Quill to work": "Quill이 작동하도록 허용하세요",
            "Choose your shortcut": "단축키를 선택하세요",
            "You're ready": "준비가 끝났어요",
            "Processing": "처리",
            "Shortcut": "단축키",
            "Optional permissions": "선택 권한",
            "Whisper will become active when the download finishes.":
                "다운로드가 끝나면 Whisper가 활성화돼요.",
            "Download continues in the background. Select Whisper after installation.":
                "다운로드가 백그라운드에서 계속돼요. 설치 후 Whisper를 선택하세요.",
            "Enable at least one recording shortcut to continue.":
                "계속하려면 녹음 단축키를 하나 이상 활성화하세요.",
            "Hold to Talk": "길게 눌러 말하기",
            "Tap to Toggle": "눌러서 전환",
            "Quit while models are downloading?":
                "모델 다운로드가 진행 중이에요. Quill을 종료할까요?",
            "Quill will cancel unfinished model downloads and delete partial files before quitting.":
                "종료하면 완료되지 않은 모델 다운로드가 취소되고 부분 다운로드 파일이 삭제돼요.",
            "Quit and Cancel Downloads": "종료하고 다운로드 취소",
            "Record only": "녹음만 하기",
            "No transcription · No model download": "전사 없음 · 모델 다운로드 없음",
            "Save audio notes now. Transcribe them later if needed. No model download or API key required.":
                "지금 오디오 노트를 저장하고 필요할 때 나중에 전사하세요. 모델 다운로드나 API 키가 필요하지 않아요.",
            "Record only · Audio notes": "녹음만 · 오디오 노트",
            "Enables automatic paste and Edit Mode when you turn them on.":
                "자동 붙여넣기와 편집 모드를 켜면 사용할 수 있어요.",
            "Record your voice and other selected audio inputs.": "음성과 선택한 다른 오디오 입력을 녹음해요.",
            "Screen & System Audio Recording": "화면 및 시스템 오디오 녹음",
            "Enables System Audio recording and optional screen context.":
                "시스템 오디오 녹음과 선택적 화면 컨텍스트를 사용할 수 있어요."
        ]
        for (key, expected) in onboardingKorean {
            let english = try localizedValue(key: key, language: "en", root: root)
            let korean = try localizedValue(key: key, language: "ko", root: root)
            assert(english == key)
            assert(korean == expected)
        }

        let localAISettingsKorean: [String: String] = [
            "Cloud": "클라우드",
            "On This Mac": "이 Mac에서",
            "Recommended": "권장",
            "This model will become active when the download finishes.":
                "다운로드가 완료되면 이 모델로 바뀌어요.",
            "This removes the downloaded Local AI model. You can download it again later.":
                "다운로드한 로컬 AI 모델을 삭제해요. 나중에 다시 다운로드할 수 있어요.",
            "Cancel Local AI model download": "로컬 AI 모델 다운로드 취소",
            "Choosing a cloud model sends your text, including Edit Mode selections and screen context, to it when the on-device model fails.":
                "클라우드 모델을 고르면 온디바이스 모델이 실패할 때 Edit Mode에서 선택한 글과 화면 문맥을 포함한 텍스트가 그 모델로 전송돼요.",
            "Choosing a cloud model sends the meeting transcript to it when the on-device model fails.":
                "클라우드 모델을 고르면 온디바이스 모델이 실패할 때 회의 전사문이 그 모델로 전송돼요.",
            "Local Context reads app and window text and analyzes screenshots on this Mac. Screenshots never leave this Mac.":
                "로컬 Context는 앱과 창의 텍스트를 읽고 스크린샷을 이 Mac에서 분석해요. 스크린샷은 이 Mac을 벗어나지 않아요.",
            "Quit while models are downloading?": "모델 다운로드가 진행 중이에요. Quill을 종료할까요?",
            "Quill will cancel unfinished model downloads and delete partial files before quitting.":
                "종료하면 완료되지 않은 모델 다운로드가 취소되고 부분 다운로드 파일이 삭제돼요.",
            "Quit and Cancel Downloads": "종료하고 다운로드 취소",
            "The best text quality, but uses more memory.": "글 정리 품질이 가장 좋지만 메모리를 더 많이 써요.",
            "The previously selected on-device model is no longer available. Explicitly select Qwen3.5 4B to continue locally.":
                "이전에 선택한 온디바이스 모델을 더 이상 사용할 수 없어요. 로컬에서 계속하려면 Qwen3.5 4B를 직접 선택하세요.",
            "The previously selected on-device model is no longer available. Context requires an image-capable model.":
                "이전에 선택한 온디바이스 모델을 더 이상 사용할 수 없어요. Context에는 이미지 지원 모델이 필요해요.",
            "Previously selected on-device model": "이전에 선택한 온디바이스 모델",
            "This on-device model is no longer available and cannot be used.": "이 온디바이스 모델은 더 이상 제공되지 않으며 사용할 수 없어요.",
            "Canceled": "취소됨"
        ]
        for (key, expected) in localAISettingsKorean {
            let english = try localizedValue(key: key, language: "en", root: root)
            let korean = try localizedValue(key: key, language: "ko", root: root)
            assert(english == key)
            assert(korean == expected)
        }
        for retiredArtifactManagementKey in [
            "Downloaded files remain on this Mac.",
            "No downloaded files remain on this Mac.",
            "Unable to delete the downloaded files. Try again.",
            "This removes any downloaded files for this retired Local AI model. It cannot be downloaded again."
        ] {
            assert(strings[retiredArtifactManagementKey] == nil)
        }

        let cloudResumeKorean = try localizedValue(
            key: "Resuming cloud transcription…",
            language: "ko",
            root: root
        )
        // The work status shows a percentage only (#697): no chunk count title.
        assert(strings["Transcribing %d of %d…"] == nil)
        assert(cloudResumeKorean == "클라우드 전사 재개 중…")
        let recoverySingularCounts: [String: String] = [
            "%lld record found.": "%lld개 기록을 찾았어요.",
            "Import %lld record…": "%lld개 기록 가져오기…",
            "%lld record is ready to import.": "%lld개 기록을 가져올 수 있어요.",
            "%lld record is already in the current history.": "%lld개 기록은 이미 현재 기록에 있어요.",
            "%lld record conflicts with the current history.": "%lld개 기록이 현재 기록과 충돌해요."
        ]
        for (key, korean) in recoverySingularCounts {
            let english = try localizedValue(key: key, language: "en", root: root)
            let localizedKorean = try localizedValue(key: key, language: "ko", root: root)
            assert(english == key)
            assert(localizedKorean == korean)
        }
        let snapshotFailureEnglish = try localizedValue(
            key: "Recovery snapshot operation could not be completed.",
            language: "en",
            root: root
        )
        let snapshotFailureKorean = try localizedValue(
            key: "Recovery snapshot operation could not be completed.",
            language: "ko",
            root: root
        )
        assert(snapshotFailureEnglish == "Recovery snapshot operation could not be completed.")
        assert(snapshotFailureKorean == "복구 보관본 작업을 완료하지 못했어요.")
        try assertAIProcessingBackendErrorTranslations(root: root)
        let partialTitleEntry = strings["Some audio recovered"]
            as? [String: Any]
        let partialTitleLocalizations = partialTitleEntry?["localizations"]
            as? [String: Any]
        let partialTitle = partialTitleLocalizations?["ko"] as? [String: Any]
        let partialTitleUnit = partialTitle?["stringUnit"] as? [String: Any]
        let partialDescriptionEntry = strings[
            "Some parts of this recording may be missing. The recovered audio is available for playback or transcription."
        ] as? [String: Any]
        let partialDescriptionLocalizations = partialDescriptionEntry?["localizations"]
            as? [String: Any]
        let partialDescription = partialDescriptionLocalizations?["ko"]
            as? [String: Any]
        let partialDescriptionUnit = partialDescription?["stringUnit"] as? [String: Any]
        assert(partialTitleUnit?["value"] as? String == "일부 오디오 복구됨")
        assert(
            partialDescriptionUnit?["value"] as? String
                == "이 녹음의 일부가 누락되었을 수 있어요. 복구된 오디오는 재생하거나 전사할 수 있어요."
        )

        for language in ["en", "ko"] {
            let infoURL = root.appendingPathComponent("Resources/Localization/\(language).lproj/InfoPlist.strings")
            let info = try String(contentsOf: infoURL, encoding: .utf8)
            assert(info.contains("NSMicrophoneUsageDescription"))
            assert(info.contains("NSSpeechRecognitionUsageDescription"))
            assert(info.contains("NSCalendarsFullAccessUsageDescription"))
            assert(info.contains("NSCalendarsUsageDescription"))
        }

        try assertTask3ExtractionCoverage(root: root, catalogStrings: strings)
        try assertTask3ReviewCoverage(root: root)
        try assertTask4SettingsExtractionCoverage(root: root, catalogStrings: strings)
        try assertTask5ApplicationMessageCoverage(root: root, catalogStrings: strings)
        try assertGoogleCalendarHealthMessageCoverage(root: root, catalogStrings: strings)
        try assertTask6OverlayCoverage(root: root, catalogStrings: strings)
        try assertLocalizedCancellationStatusReset(root: root)
        try assertTask9LocalAISettingsCoverage(root: root)

        try assertFinalManagedSourceAudit(root: root, catalogStrings: strings)
        try assertIntentionalEnglishProductCopy(root: root, catalogStrings: strings)
        try assertRegularSettingsCardTitleCoverage(root: root, catalogStrings: strings)
        try assertCatalogPlaceholderCompatibility(catalogStrings: strings)
        try assertDeveloperDiagnosticsAreExcluded(catalogStrings: strings)
        try assertRepresentativeProductionKoreanTranslations(catalogStrings: strings)
        try assertInfoPlistTranslations(root: root)

        let settingsSource = try String(contentsOf: root.appendingPathComponent("Sources/SettingsView.swift"), encoding: .utf8)
        assert(settingsSource.contains("verbatimName: appState.systemDefaultMicrophoneDisplayName(),"))
        assert(settingsSource.contains("verbatimName: device.name,"))
        assert(settingsSource.contains("init(title: LocalizedStringKey"))
        assert(settingsSource.contains("init(verbatimName: String"))
        assert(settingsSource.contains("SettingsCard(\"Audio Source\""))
        assert(settingsSource.contains("ForEach(AudioRecordingSource.allCases)"))
        assert(settingsSource.contains("catalogKey: source.titleKey"))
        for legacyKey in [
            "System Default + System Audio",
            "  System Default + System Audio",
            "✓ System Default + System Audio"
        ] {
            assert(strings[legacyKey] == nil, "Unexpected legacy localization key: \(legacyKey)")
        }
        for key in [
            "Auto Detect", "Audio Input", "Audio Source", "Microphone",
            "System Default", "System Default (%@)", "System Audio", "Microphone + System Audio",
            "%@ + System Audio", "Choose what Quill records.",
            "Used for Microphone and Microphone + System Audio."
        ] {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            for language in ["en", "ko"] {
                assert(!(((localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? "").isEmpty, "Missing \(language) input localization for \(key)")
            }
        }
        for key in [
            "General", "Appearance", "Models", "Prompts", "Shortcuts", "Input", "About",
            "My calendars", "Shared calendars", "Primary", "My calendar", "Shared",
            "Use API Provider transcription to choose a final output language.",
            "Enable post-processing to choose a final output language.",
            "Final transcript language for post-processing.",
            "Used for context inference, with a text-only retry when screenshot analysis fails. Screenshot analysis requires a model that accepts image input."
        ] {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            assert(!(((localizations?["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? "").isEmpty)
            assert(!(((localizations?["ko"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? "").isEmpty)
        }
        for key in ["Relaunching...", "%@ restores the audio state it changed when dictation ends.", "When enabled, %@ retries or falls back to the literal transcript if post-processing looks like it answered the dictated text instead of cleaning it.", "When on, your clipboard manager (Paste, Raycast, Maccy, etc.) records each dictation so you can find it in your recent history. When off, %@ marks dictations transient and your clipboard manager skips them."] {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            let en = (((localizations?["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
            let ko = (((localizations?["ko"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
            assert(en != ko, "Expected Korean regular Settings translation for \(key)")
        }
        for key in ["Transcription Model", "Used for speech-to-text transcription.", "Post-Processing Model", "Cleans up transcripts and applies formatting.", "Context Model", "Uses active-window context to improve transcription.", "Vision Model", "Analyzes screenshots for visual context.", "Same as spoken language", "English", "Portuguese"] {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            for language in ["en", "ko"] {
                assert(!(((localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? "").isEmpty, "Missing required Task 4 \(language) key: \(key)")
            }
        }

        let noteBrowserSource = try String(
            contentsOf: root.appendingPathComponent("Sources/NoteBrowserView.swift"),
            encoding: .utf8
        )
        // The toolbar is the shared QuillNoteUI view (#697): the Note
        // Browser passes it strings already localized from this catalog.
        assert(noteBrowserSource.contains("private func toolbarLabels(_ actionState: NoteBrowserActionState) -> NoteToolbarLabels"))
        assert(noteBrowserSource.contains("delete: localizedCatalogString(\"Delete note\")"))

        let noteBrowserKeys = [
            "Choose a model for retranscription",
            "Set up a model for retranscription",
            "Transcribe Recording",
            "The selected model is used for this transcription only. Your transcription setting stays the same.",
            "Set up a model in Settings to retry transcription.",
            "Your recording is safely stored.",
            "Ready to retry transcription",
            "Choose Retry Transcription to try again.",
            "No transcript text to copy.",
            "Save Files",
            "Choose what to save and where.",
            "Items to Save",
            "Transcript Text",
            "Recording File",
            "No transcript text is available.",
            "The saved recording file could not be found.",
            "Text Format",
            "Plain Text (.txt)",
            "Markdown (.md)",
            "File Name",
            "Save Location",
            "Choose a folder for the exported files.",
            "The previous save folder is unavailable. Choose another folder.",
            "Save 2 Files",
            "Save File",
            "Replace Existing Files?",
            "Replace",
            "Saved 2 files.",
            "Recording file saved.",
            "Transcript text saved.",
            "The transcript text could not be saved.",
            "The recording file could not be saved.",
            "Audio only",
            "Audio-only recording",
            "Audio recording",
            "Not transcribed",
            "Saved without transcription. You can transcribe it later.",
            "Transcribe audio"
        ]
        for key in noteBrowserKeys {
            let localizations = (strings[key] as? [String: Any])?["localizations"]
                as? [String: Any]
            for language in ["en", "ko"] {
                let value = (((localizations?[language] as? [String: Any])?["stringUnit"]
                    as? [String: Any])?["value"] as? String) ?? ""
                assert(!value.isEmpty, "Missing \(language) Note Browser key: \(key)")
            }
        }
        let audioOnlyTooltip = (strings["Audio-only recording"] as? [String: Any])?["localizations"]
            as? [String: Any]
        let audioOnlyTooltipEnglish = (((audioOnlyTooltip?["en"] as? [String: Any])?["stringUnit"]
            as? [String: Any])?["value"] as? String) ?? ""
        let audioOnlyTooltipKorean = (((audioOnlyTooltip?["ko"] as? [String: Any])?["stringUnit"]
            as? [String: Any])?["value"] as? String) ?? ""
        assert(audioOnlyTooltipEnglish == "Audio-only recording")
        assert(audioOnlyTooltipKorean == "오디오 전용 녹음")

        let hangulPattern = try NSRegularExpression(pattern: "[가-힣]")
        let sourceFiles = [
            "Sources/NoteBrowserView.swift",
            "Sources/NoteListRowDisplayData.swift",
            "Sources/NoteBrowserRecovery.swift",
            "Sources/NoteFileExport.swift",
            "Sources/NoteFileExportView.swift"
        ]
        for sourceFile in sourceFiles {
            let source = try String(contentsOf: root.appendingPathComponent(sourceFile), encoding: .utf8)
            let lines = source.components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                guard hangulPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                assertionFailure("Unexpected Hangul literal in \(sourceFile):\(index + 1)")
            }
        }

        print("LocalizationResourceTests passed")
    }

    /// The issue copy keys live in the shared core (private#191), so string
    /// extraction can't see them. Every key any code, operation, or reason can
    /// ask for must be in the catalog, or users see raw English keys.
    private static func testSharedIssueCopyKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let reasons: [PostProcessingFailureReason?] = [
            nil, .requestTimedOut, .contextBudgetExceeded, .emptyOutput, .invalidResponse, .serviceRequestFailed
        ]
        let operations: [QuillUserIssueOperation?] = [nil, .postProcessing, .commandTransform]
        final class Keys: @unchecked Sendable { var all: Set<String> = [] }
        let keys = Keys()
        let localizer = QuillUserIssueLocalizer(
            string: { keys.all.insert($0); return $0 },
            seconds: { _ in keys.all.insert("%g seconds"); return "" }
        )
        for code in QuillUserIssueCode.allCases {
            for operation in operations {
                for reason in reasons {
                    let context = QuillUserIssueContext(
                        httpStatus: 500, providerHost: "api.example.com", providerCode: "synthetic",
                        modelID: "synthetic/model", localBackend: "Synthetic", processExitCode: 1,
                        retryExhausted: true, meetingSummaryFailureSubtype: .jsonSchema,
                        operation: operation, postProcessingFailureReason: reason, requestTimeoutSeconds: 30
                    )
                    _ = QuillUserIssueRecord(code: code, context: context).presentation(localize: localizer)
                    if let title = QuillUserIssueRecord(code: code, context: context).recoveryAction.titleKey {
                        keys.all.insert(title)
                    }
                }
            }
        }
        keys.all.insert("No")
        let missing = keys.all.filter { !$0.isEmpty && strings[$0] == nil }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared issue copy keys missing from the catalog: \(missing)")
        }
    }

    /// Every title the shared work-status table (#697) and the toolbar's
    /// shared labels can produce, including the iPhone-only states the Mac
    /// never sends, is translated, so the Mac can show any of them.
    private static func testSharedWorkStatusKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = Set(
            NoteWorkStatus.allTitleKeys
                + NoteToolbarFirstAction.allCases.compactMap(\.labelKey)
                + NoteToolbarWork.allCases.map(\.progressLabelKey)
        )
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared work-status keys missing from the catalog: \(missing)")
        }
    }

    /// The note list's selection-mode buttons read their titles from shared
    /// keys (Select All #702, Done or Cancel #779), looked up at run time.
    private static func testSharedSelectionKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = Set(
            NoteSelectionExitAction.allCases.map(\.titleKey)
                + [NoteSelectAllAction.selectAll.titleKey, NoteSelectAllAction.deselectAll.titleKey]
        )
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared selection keys missing from the catalog: \(missing)")
        }
    }

    /// The saved summary's notices read their titles and details from the
    /// shared table (#697), so every key must be translated here.
    private static func testSharedSummaryNoticeKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = Set(NoteSummaryNotice.allCases.flatMap { [$0.titleKey, $0.detailKey, $0.action?.titleKey].compactMap { $0 } })
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared summary notice keys missing from the catalog: \(missing)")
        }
    }

    /// The note detail's meta tags read their words from the shared
    /// NoteMetaTags (#697), so every key must be translated here.
    private static func testSharedMetaTagKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let missing = Set(NoteMetaTags.allCopyKeys).filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared meta tag keys missing from the catalog: \(missing)")
        }
    }

    /// The transcript's notices read their copy from the shared table (#697).
    private static func testSharedTranscriptNoticeKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let missing = Set(NoteTranscriptNotice.allCopyKeys + NoteSpeakerCopy.allKeys).filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared transcript notice keys missing from the catalog: \(missing)")
        }
    }

    /// The empty states read their copy from the shared table (#697).
    private static func testSharedEmptyStateKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let missing = Set(NoteEmptyStateCopy.allKeys).filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared empty-state keys missing from the catalog: \(missing)")
        }
    }

    /// The Keep/Use comparisons read their copy from the shared keys (#697).
    private static func testSharedComparisonKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = NoteComparisonCopy.transcript.allKeys + NoteComparisonCopy.summary.allKeys
            + [NoteComparisonCopy.editedNote, NoteComparisonCopy.oneChange, NoteComparisonCopy.manyChangesFormat,
               NoteComparisonCopy.speakersDropped]
        let missing = Set(keys).filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared comparison keys missing from the catalog: \(missing)")
        }
    }

    /// A failed API key check reads its copy from the shared keys (#697).
    private static func testSharedAPIKeyCheckKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = [
            CloudAPIKeyCheckCopy.notFoundKey, CloudAPIKeyCheckCopy.rateLimitedKey,
            CloudAPIKeyCheckCopy.unreachableKey, CloudAPIKeyCheckCopy.invalidURLKey,
            "This http URL was blocked. Enter an https URL.",
        ]
        let missing = Set(keys).filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared API key check keys missing from the catalog: \(missing)")
        }
    }

    /// The delete confirmation and Save Files' stale-summary note read their
    /// copy from shared keys both apps translate (quill-universal-private#281, #282).
    private static func testSharedDeletionAndExportKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = Set(
            NoteDeletionConfirmation.Message.allCases.map(\.key)
                + [
                    NoteDeletionConfirmation.Title.deleteNote.key,
                    NoteDeletionConfirmation.Title.deleteNoteAndRecordingPieces.key,
                    NoteDeletionConfirmation.Title.deleteNotes(count: 2).key,
                    NoteExportPlan.summaryStaleNoteKey
                ]
        )
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }.sorted()
        guard missing.isEmpty else {
            throw TestFailure("Shared deletion and export keys missing from the catalog: \(missing)")
        }
    }

    /// The consent prompt, rows, and withdrawal read their copy from the
    /// shared keys both apps translate, so the two apps say the same thing.
    private static func testSharedCloudConsentKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = [
            CloudConsentCopy.titleFormatKey,
            CloudConsentCopy.sendKey,
            CloudConsentCopy.cancelKey,
            CloudConsentCopy.cancelClearsKeyKey,
            CloudConsentCopy.cancelChangesNothingKey,
            CloudConsentCopy.withdrawBusyKey,
            CloudConsentCopy.bodyKey(mentionsScreenContext: true),
            CloudConsentCopy.sectionTitleKey,
            CloudConsentCopy.agreedOnFormatKey,
            CloudConsentCopy.notAgreedKey,
            CloudConsentCopy.withdrawKey,
            CloudConsentCopy.agreeToSavedKeyKey,
            CloudConsentCopy.withdrawFooterKey,
            CloudConsentCopy.withdrawTitleKey,
            CloudConsentCopy.withdrawNothingMoreFormatKey,
            CloudConsentCopy.withdrawEffectKey(onMac: true),
        ]
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }
        guard missing.isEmpty else {
            throw TestFailure("Shared cloud consent keys missing from the catalog: \(missing)")
        }
    }

    /// The Optimize Storage row reads its copy from the shared keys both apps translate.
    private static func testSharedAudioOffloadKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = [
            NoteAudioOffloadCopy.toggleKey,
            NoteAudioOffloadCopy.detailKey,
            NoteAudioOffloadCopy.needsSyncKey,
        ]
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }
        guard missing.isEmpty else {
            throw TestFailure("Shared Optimize Storage keys missing from the catalog: \(missing)")
        }
    }

    private static func testSharedICloudDeleteKeysAreInTheCatalog(_ strings: [String: Any]) throws {
        let keys = [
            NoteAudioICloudDeleteCopy.titleOneFormatKey,
            NoteAudioICloudDeleteCopy.titleManyFormatKey,
            NoteAudioICloudDeleteCopy.messageKey,
            NoteAudioICloudDeleteCopy.downloadThenDeleteKey,
            NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey,
            NoteAudioICloudDeleteCopy.progressFormatKey,
            NoteAudioICloudDeleteCopy.progressDetailKey,
            NoteAudioICloudDeleteCopy.notEnoughSpaceTitleKey,
            NoteAudioICloudDeleteCopy.notEnoughSpaceMessageFormatKey,
            NoteAudioICloudDeleteCopy.downloadFailedTitleKey,
            NoteAudioICloudDeleteCopy.downloadFailedMessageKey,
            NoteAudioICloudDeleteCopy.cannotCheckTitleKey,
            NoteAudioICloudDeleteCopy.cannotCheckMessageKey,
            NoteAudioICloudDeleteCopy.syncPausedTitleKey,
            NoteAudioICloudDeleteCopy.syncPausedMessageKey,
            NoteAudioTurnOffCopy.titleOneFormatKey,
            NoteAudioTurnOffCopy.titleManyFormatKey,
            NoteAudioTurnOffCopy.messageKey,
            NoteAudioTurnOffCopy.downloadThenTurnOffKey,
            NoteAudioTurnOffCopy.turnOffWithoutDownloadingKey,
            NoteAudioTurnOffCopy.progressFormatKey,
            NoteAudioTurnOffCopy.progressDetailKey,
            NoteAudioTurnOffCopy.notEnoughSpaceMessageFormatKey,
            NoteAudioTurnOffCopy.downloadFailedMessageKey,
            NoteAudioTurnOffCopy.cannotCheckTitleKey,
            NoteAudioTurnOffCopy.cannotCheckMessageKey,
            NoteAudioTurnOffCopy.syncPausedMessageKey,
        ] + [NoteAudioPlaceDeleteCopy.googleDrive].flatMap { copy in
            [copy.titleOneFormatKey, copy.titleManyFormatKey, copy.messageKey, copy.progressFormatKey,
             copy.progressDetailKey, copy.notEnoughSpaceMessageFormatKey, copy.downloadFailedMessageKey,
             copy.cannotCheckTitleKey, copy.cannotCheckMessageKey, copy.syncPausedMessageKey]
        } + NoteSyncPlaceMove.allCopyKeys + NoteSyncDriveCopy.allKeys
        let missing = keys.filter { key in
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            return ["en", "ko"].contains { language in
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                return (unit?["value"] as? String ?? "").isEmpty
            }
        }
        guard missing.isEmpty else {
            throw TestFailure("Shared Turn Off and Delete keys missing from the catalog: \(missing)")
        }
    }

    private static func assertTask3ExtractionCoverage(root: URL, catalogStrings: [String: Any]) throws {
        let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            "xcstringstool", "extract", "--SwiftUI", "--modern-localizable-strings",
            "--output-format", "xcstrings", "-o", temporaryDirectory.path,
            "Sources/SetupView.swift", "Sources/SetupStepViews.swift", "Sources/SetupComponents.swift",
            "Sources/SetupController.swift", "Sources/SetupScenes.swift", "Sources/SetupSyncDevices.swift",
            "Sources/MenuBarView.swift", "Sources/HistoryRecoveryView.swift",
            "Sources/App.swift", "Sources/AppDelegate.swift", "Sources/SetupFlow.swift"
        ]
        try process.run()
        process.waitUntilExit()
        assert(process.terminationStatus == 0, "Task 3 localization extraction failed")

        let extractedURL = temporaryDirectory.appendingPathComponent("Localizable.xcstrings")
        let extractedData = try Data(contentsOf: extractedURL)
        let extractedCatalog = try JSONSerialization.jsonObject(with: extractedData) as! [String: Any]
        let extractedStrings = extractedCatalog["strings"] as! [String: Any]
        let exclusions: Set<String> = ["Open Run Log"]
        for extractedKey in extractedStrings.keys where !exclusions.contains(extractedKey) {
            let key = catalogKey(forExtractedKey: extractedKey)
            let entry = catalogStrings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            for language in ["en", "ko"] {
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                assert(!(unit?["value"] as? String ?? "").isEmpty, "Missing Task 3 \(language) translation for \(key)")
            }
        }
    }

    private static func assertTask3ReviewCoverage(root: URL) throws {
        let appDelegateSource = try String(
            contentsOf: root.appendingPathComponent("Sources/AppDelegate.swift"),
            encoding: .utf8
        )
        assert(appDelegateSource.contains("isSettingsMenuItemTitle($0.title, localizedSettingsTitle: String(localized: \"Settings...\"))"))

        let testSource = try String(
            contentsOf: root.appendingPathComponent("Tests/LocalizationResourceTests.swift"),
            encoding: .utf8
        )
        guard let argumentsStart = testSource.range(of: "process.arguments = ["),
              let argumentsEnd = testSource.range(of: "        ]", range: argumentsStart.upperBound..<testSource.endIndex) else {
            assertionFailure("Task 3 extraction arguments are missing")
            return
        }
        let arguments = String(testSource[argumentsStart.lowerBound..<argumentsEnd.lowerBound])
        assert(arguments.contains("Sources/AppDelegate.swift"))
        assert(arguments.contains("Sources/SetupFlow.swift"))
    }


    private static func assertTask4SettingsExtractionCoverage(root: URL, catalogStrings: [String: Any]) throws {
        let settingsURL = root.appendingPathComponent("Sources/SettingsView.swift")
        let source = try String(contentsOf: settingsURL, encoding: .utf8)
        let startMarker = "// localization-exclusion: developer-diagnostics-start"
        let endMarker = "// localization-exclusion: developer-diagnostics-end"
        assert(source.components(separatedBy: startMarker).count == 3, "Expected exactly two developer diagnostic start markers")
        assert(source.components(separatedBy: endMarker).count == 3, "Expected exactly two developer diagnostic end markers")

        var remaining = source
        var excluded = ""
        while let start = remaining.range(of: startMarker), let end = remaining.range(of: endMarker, range: start.upperBound..<remaining.endIndex) {
            excluded += String(remaining[start.lowerBound..<end.upperBound])
            remaining.removeSubrange(start.lowerBound..<end.upperBound)
        }
        assert(excluded.contains("struct DebugSettingsView"))
        assert(excluded.contains("struct RunLogView"))
        assert(excluded.contains("struct RunLogEntryView"))
        assert(excluded.contains("struct PipelineStepView"))
        assert(remaining.contains("struct AppearanceSettingsView"))
        assert(remaining.contains("struct ModelsSettingsView"))
        assert(remaining.contains("struct VoiceMacroEditorView"))
        assert(remaining.contains("struct ModelRowView"))

        let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("quill-localization-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        let filteredSettingsURL = temporaryDirectory.appendingPathComponent("SettingsView.swift")
        try remaining.write(to: filteredSettingsURL, atomically: true, encoding: .utf8)

        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcstringstool", "extract", "--SwiftUI", "--modern-localizable-strings", "--output-format", "xcstrings", "-o", temporaryDirectory.path, filteredSettingsURL.path, "Sources/ModelDropdownView.swift"]
        try process.run()
        process.waitUntilExit()
        assert(process.terminationStatus == 0, "Task 4 localization extraction failed")

        let extractedData = try Data(contentsOf: temporaryDirectory.appendingPathComponent("Localizable.xcstrings"))
        let extracted = try JSONSerialization.jsonObject(with: extractedData) as! [String: Any]
        for extractedKey in (extracted["strings"] as! [String: Any]).keys where !extractedKey.isEmpty {
            let key = catalogKey(forExtractedKey: extractedKey)
            let entry = catalogStrings[key] as? [String: Any]
            let localizations = entry?["localizations"] as? [String: Any]
            for language in ["en", "ko"] {
                let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                assert(!(unit?["value"] as? String ?? "").isEmpty, "Missing Task 4 \(language) translation for \(key)")
            }
        }
    }

    private static func assertTask5ApplicationMessageCoverage(root: URL, catalogStrings: [String: Any]) throws {
        let appState = try String(contentsOf: root.appendingPathComponent("Sources/AppState.swift"), encoding: .utf8)
        let helper = try String(contentsOf: root.appendingPathComponent("Sources/LocalizedUserMessage.swift"), encoding: .utf8)
        let requiredPrefixes = [
            "Unable to clear run history", "Unable to delete run history entry",
            "Failed to save note title", "Failed to save transcript edit",
            "Unable to save recovery entry"
        ]
        for key in requiredPrefixes {
            assert(appState.contains("localizedCatalogString(\"\(key)\")"), "Missing Task 5 localized error prefix: \(key)")
            assertCatalogTranslations(for: key, catalogStrings: catalogStrings)
        }
        let guidance = "Unable to save the audio file. Check disk space or file permissions and try again."
        assert(appState.contains("localizedCatalogString(\"\(guidance)\")"))
        assertCatalogTranslations(for: guidance, catalogStrings: catalogStrings)
        let screenPermissionDetail = "Screen Recording access was not granted."
        let screenPermissionKey = "%@\n\nQuill requires Screen Recording permission to capture screenshots for context-aware transcription.\n\nGo to System Settings > Privacy & Security > Screen Recording and enable Quill."
        let screenshotFailureKey = "Failed to capture screenshot: %@\n\nA screenshot is required for context-aware transcription. Recording has been stopped."
        assertCatalogTranslations(for: screenPermissionDetail, catalogStrings: catalogStrings)
        assertCatalogTranslations(for: screenPermissionKey, catalogStrings: catalogStrings)
        assertCatalogTranslations(for: screenshotFailureKey, catalogStrings: catalogStrings)
        assert(helper.contains("static func screenRecordingPermission(detail: String, language: String, bundle: Bundle)"))
        assert(helper.contains("static func screenshotFailure(detail: String, language: String, bundle: Bundle)"))
        assert(appState.contains("showScreenshotPermissionAlert(message: localizedCatalogString(\"Screen Recording access was not granted.\"))"))
        assert(appState.contains("alert.informativeText = LocalizedUserMessage.screenRecordingPermission(detail: message)"))
        assert(appState.contains("alert.informativeText = LocalizedUserMessage.screenshotFailure(detail: message)"))
        assert(!appState.contains("LocalizedUserMessage.screenRecordingPermission(detail: message) +"))
        assert(!appState.contains("LocalizedUserMessage.screenshotFailure(detail: message) +"))
    }

    private static func assertGoogleCalendarHealthMessageCoverage(
        root: URL,
        catalogStrings: [String: Any]
    ) throws {
        let appState = try managedSource("Sources/AppState.swift", root: root)
        let settings = try managedSource("Sources/SettingsView.swift", root: root)
        let fixedKeys = [
            "Google Calendar needs reconnecting.",
            "Google Calendar needs reconnecting. Reconnect to restore meeting reminders and calendar-based note titles.",
            "Google Calendar needs reconnecting. Reconnect to restore meeting reminders.",
            "Google Calendar needs reconnecting. Calendar-based note titles may be unavailable.",
            "Some Google calendars could not be refreshed. Reminders may be incomplete.",
            "Some Google calendars could not be refreshed. Calendar-based note titles may be incomplete.",
            "Quill can’t access Google Calendar. Reconnect to restore meeting reminders and calendar-based note titles.",
            "Quill couldn’t refresh Google Calendar just now. Recording still works; reminders or note titles may be incomplete.",
            "Reconnect Google Calendar to keep meeting recording reminders working.",
            "Calendar reminders may be incomplete until the next successful refresh."
        ]
        let formattedKeys = [
            "Unable to refresh Google Calendar reminders: %@",
            "Unable to refresh Google Calendar: %@",
            "Unable to refresh Google Calendar for note titles: %@"
        ]

        for key in fixedKeys + formattedKeys {
            assertCatalogTranslations(for: key, catalogStrings: catalogStrings, requiresTranslation: true)
        }
        for key in fixedKeys where appState.contains(key) {
            assert(appState.contains("localizedCatalogString(\"\(key)\")"), "Calendar message bypasses the catalog: \(key)")
        }
        for key in fixedKeys where settings.contains(key) {
            assert(settings.contains("localizedCatalogString(\"\(key)\")"), "Settings fallback bypasses the catalog: \(key)")
        }
        for key in formattedKeys {
            assert(appState.contains("localizedCatalogFormat(\"\(key)\", error.localizedDescription)"), "Calendar detail must stay a verbatim format argument: \(key)")
        }
    }

    private static func assertTask6OverlayCoverage(root: URL, catalogStrings: [String: Any]) throws {
        let recordingOverlay = try String(contentsOf: root.appendingPathComponent("Sources/RecordingOverlay.swift"), encoding: .utf8)
        let meetingOverlay = try String(contentsOf: root.appendingPathComponent("Sources/MeetingReminderOverlay.swift"), encoding: .utf8)
        let helper = try String(contentsOf: root.appendingPathComponent("Sources/OverlayDisplayCopy.swift"), encoding: .utf8)

        assert(helper.contains("static func meetingStarts("))
        assert(helper.contains("static func inputChanged("))
        assert(helper.contains("static func updateAvailable("))
        assert(meetingOverlay.contains("OverlayDisplayCopy.meetingStarts(at: startTimeText(for: start))"))
        assert(meetingOverlay.contains("Text(displayData.title)"))
        assert(recordingOverlay.contains("UpdateAvailableOverlayView(version: state.updateVersion"))
        assert(recordingOverlay.contains("Text(verbatim: OverlayDisplayCopy.updateAvailable(version: version))"))
        assert(recordingOverlay.contains("var helpText: LocalizedStringKey"))
        assert(recordingOverlay.contains("var displayName: LocalizedStringKey"))
        assert(recordingOverlay.contains("isStaticQuillName"))

        for key in [
            "Centered", "Notch Sides",
            "Show the recording overlay centered below the notch.",
            "Show recording status beside the notch when supported. Update alerts stay centered.",
            "Elapsed time · click to switch audio input",
            "Hover for elapsed time · click to switch audio input",
            "Switch audio input",
            "Starts at %@", "Input changed to %@", "Update available", "Update available: %@",
            "Start", "Close",
            "Audio input", "Meeting starting: %@",
            "Stop recording", "Dismiss", "Transcribing...", "Done"
        ] {
            assertCatalogTranslations(for: key, catalogStrings: catalogStrings)
        }

        assertCatalogTranslations(for: "Recording Overlay", catalogStrings: catalogStrings)
        for key in [
            "Notch-side menu-bar overlay",
            "Shows recording status beside the camera notch when supported, without covering app tabs or toolbars.",
            "Centered drop-down pill",
            "Shows a single centered pill below the menu bar. More visible, but it can cover a thin strip of the active app.",
            "Waveform display",
            "Waveform only",
            "Show the live audio waveform while recording.",
            "Show elapsed time on hover",
            "Show the waveform; hover it to peek the elapsed recording time.",
            "Show elapsed time instead of waveform",
            "Replace the waveform with a running elapsed-time counter.",
            "Show on", "Active window (default)", "Primary display",
            "Selected", "Not selected"
        ] {
            assertCatalogTranslations(for: key, catalogStrings: catalogStrings, requiresTranslation: true)
        }

        let settings = try managedSource("Sources/SettingsView.swift", root: root)
        // The single-choice rows read their state through OptionRowLabel's
        // shared modifier (#625); the rest still spell it out.
        assert(settings.components(separatedBy: "localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\")").count == 2)
        let optionRow = try managedSource("Sources/OptionRow.swift", root: root)
        assert(optionRow.contains("localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\")"))
        assert(settings.components(separatedBy: ".optionRowAccessibility(isSelected: isSelected)").count == 4)
    }

    private static func assertTask9LocalAISettingsCoverage(root: URL) throws {
        let settings = try managedSource("Sources/SettingsView.swift", root: root)
        let localAIModel = try managedSource("Sources/LocalAIModel.swift", root: root)
        let localAIModelRow = try managedSource("Sources/LocalAIModelRowView.swift", root: root)

        assert(settings.contains("Section(localizedCatalogString(section))"))
        assert(settings.contains("localizedCatalogString(\"Recommended\")"))
        assert(localAIModel.contains("func localizedDescription("))
        assert(localAIModel.contains("func localizedDisplayText("))
        assert(localAIModel.contains("localizedCatalogString(\"Canceled\""))
        assert(localAIModel.contains("localizedCatalogString(\"Starting...\""))
        assert(localAIModelRow.contains("model.localizedDescription()"))
        assert(localAIModelRow.contains("state.progress.localizedDisplayText()"))
        assert(
            localAIModelRow.contains(
                "localizedCatalogString(isSelected ? \"Selected\" : \"Not selected\")"
            )
        )
    }

    private static func assertLocalizedCancellationStatusReset(root: URL) throws {
        let appState = try String(contentsOf: root.appendingPathComponent("Sources/AppState.swift"), encoding: .utf8)
        assert(appState.components(separatedBy: "let cancelledStatus = localizedCatalogString(\"Cancelled\")").count == 3)
        assert(appState.components(separatedBy: "statusText = cancelledStatus").count == 3)
        assert(appState.components(separatedBy: "statusText == cancelledStatus").count == 3)
        assert(appState.components(separatedBy: "matching: [cancelledStatus]").count == 3)
        assert(!appState.contains("statusText == \"Cancelled\""))
        assert(!appState.contains("matching: [\"Cancelled\"]"))
    }


    private struct TestFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static func validateBundle(at appURL: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: appURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw TestFailure("App bundle does not exist: \(appURL.path)")
        }

        let resourcesURL = appURL.appendingPathComponent("Contents/Resources", isDirectory: true)
        let requiredInfoKeys = ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription"]
        var languageBundles: [String: Bundle] = [:]
        for language in ["en", "ko"] {
            let localizationURL = resourcesURL.appendingPathComponent("\(language).lproj", isDirectory: true)
            for fileName in ["Localizable.strings", "InfoPlist.strings"] {
                let fileURL = localizationURL.appendingPathComponent(fileName)
                guard FileManager.default.fileExists(atPath: fileURL.path) else {
                    throw TestFailure("Missing bundled localization resource: \(fileURL.path)")
                }
            }
            guard let bundle = Bundle(url: localizationURL) else {
                throw TestFailure("Unable to load language bundle: \(localizationURL.path)")
            }
            languageBundles[language] = bundle

            let infoValues = NSDictionary(contentsOf: localizationURL.appendingPathComponent("InfoPlist.strings")) as? [String: String] ?? [:]
            guard Set(infoValues.keys) == Set(requiredInfoKeys) else {
                throw TestFailure("Unexpected bundled InfoPlist.strings keys for \(language)")
            }
            for key in requiredInfoKeys where infoValues[key]?.isEmpty != false {
                throw TestFailure("Missing bundled \(language) InfoPlist value for \(key)")
            }
        }

        let representativeStatic: [String: [String: String]] = [
            "en": ["Continue": "Continue", "Settings...": "Settings...", "Start Dictating": "Start Dictating"],
            "ko": ["Continue": "계속", "Settings...": "설정...", "Start Dictating": "받아쓰기 시작"]
        ]
        for language in ["en", "ko"] {
            guard let bundle = languageBundles[language] else { continue }
            for (key, expected) in representativeStatic[language] ?? [:] {
                let value = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                guard value == expected else {
                    throw TestFailure("Unexpected bundled \(language) value for \(key): \(value)")
                }
            }
        }

        try assertBundledDynamicString(
            key: "Input changed to %@",
            arguments: ["Studio Display"],
            expected: ["en": "Input changed to Studio Display", "ko": "입력이 Studio Display(으)로 변경됨"],
            languageBundles: languageBundles
        )
        try assertBundledDynamicString(
            key: "Meeting starts in %d minutes",
            arguments: [3],
            expected: ["en": "Meeting starts in 3 minutes", "ko": "회의가 3분 후 시작돼요"],
            languageBundles: languageBundles
        )
        try assertBundledDynamicString(
            key: "Welcome to %@",
            arguments: ["Quill"],
            expected: ["en": "Welcome to Quill", "ko": "Quill에 오신 걸 환영해요."],
            languageBundles: languageBundles
        )


        let placeholderPattern = try NSRegularExpression(pattern: #"%(?:@|d|lld|arg)"#)
        for key in ["Input changed to %@", "Meeting starts in %d minutes", "Welcome to %@"] {
            let expectedPlaceholders = placeholders(in: key, pattern: placeholderPattern)
            for language in ["en", "ko"] {
                guard let bundle = languageBundles[language] else { continue }
                let localized = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
                guard placeholders(in: localized, pattern: placeholderPattern) == expectedPlaceholders else {
                    throw TestFailure("Bundled \(language) placeholder mismatch for \(key)")
                }
            }
        }
    }

    private static func assertBundledDynamicString(
        key: String,
        arguments: [CVarArg],
        expected: [String: String],
        languageBundles: [String: Bundle]
    ) throws {
        for language in ["en", "ko"] {
            guard let bundle = languageBundles[language], let expectedValue = expected[language] else { continue }
            let localized = bundle.localizedString(forKey: key, value: nil, table: "Localizable")
            let value = String(format: localized, locale: Locale(identifier: language), arguments: arguments)
            guard value == expectedValue else {
                throw TestFailure("Unexpected bundled \(language) dynamic value for \(key): \(value)")
            }
        }
    }

    private static func assertFinalManagedSourceAudit(root: URL, catalogStrings: [String: Any]) throws {
        let managedSourceFiles = [
            "Sources/NoteBrowserView.swift", "Sources/NoteListRowDisplayData.swift",
            "Sources/SetupView.swift", "Sources/SetupStepViews.swift", "Sources/SetupComponents.swift",
            "Sources/SetupController.swift", "Sources/SetupScenes.swift", "Sources/SetupSyncDevices.swift",
            "Sources/MenuBarView.swift", "Sources/ShortcutComponents.swift",
            "Sources/App.swift",
            "Sources/AppDelegate.swift", "Sources/SetupFlow.swift", "Sources/SettingsView.swift",
            "Sources/HistoryRecoveryView.swift", "Sources/CalendarIntegrationModels.swift",
            "Sources/ModelDropdownView.swift", "Sources/AppState.swift", "Sources/AudioImportOptions.swift",
            "Sources/LocalAIModel.swift", "Sources/LocalAIModelRowView.swift",
            "Sources/CalendarRecordingReminderScheduler.swift", "Sources/LocalizedUserMessage.swift",
            "Sources/UpdateManager.swift", "Sources/NativeWhisperModel.swift",
            "Sources/TranscriptionLanguage.swift", "Sources/TranscriptionModel.swift",
            "Sources/RecordingOverlay.swift", "Sources/MeetingReminderOverlay.swift",
            "Sources/OverlayDisplayCopy.swift"
        ]
        for sourceFile in managedSourceFiles {
            assert(FileManager.default.fileExists(atPath: root.appendingPathComponent(sourceFile).path), "Missing managed source file: \(sourceFile)")
        }

        let extractedKeys = try extractManagedKeys(root: root, sourceFiles: managedSourceFiles)
        let exactNonCatalogSwiftUIKeys: Set<String> = [
            "Open Run Log", "·", "API", "Legacy mlx-whisper"
        ]
        for extractedKey in extractedKeys where !extractedKey.isEmpty && !exactNonCatalogSwiftUIKeys.contains(extractedKey) {
            assertCatalogTranslations(
                for: catalogKey(forExtractedKey: extractedKey),
                catalogStrings: catalogStrings,
                requiresTranslation: true
            )
        }

        let customLookupPattern = try NSRegularExpression(pattern: #"localizedCatalogString\(\s*\"((?:\\.|[^\"\\])*)\""#)
        for sourceFile in managedSourceFiles {
            let source = try managedSource(sourceFile, root: root)
            let range = NSRange(source.startIndex..., in: source)
            for match in customLookupPattern.matches(in: source, range: range) {
                guard let keyRange = Range(match.range(at: 1), in: source) else { continue }
                let key = String(source[keyRange])
                    .replacingOccurrences(of: #"\n"#, with: "\n")
                    .replacingOccurrences(of: #"\""#, with: #"""#)
                    .replacingOccurrences(of: #"\\"#, with: #"\"#)
                assertCatalogTranslations(for: key, catalogStrings: catalogStrings)
            }
        }

        let hangulPattern = try NSRegularExpression(pattern: "[가-힣]")
        let exactHangulExceptions: Set<String> = [
            #"TranscriptionLanguage(code: "ko", displayName: "한국어"),"#,
            #"description: "시스템 내장 · 온디바이스 · 빠름""#,
            #"description: "빠름 · 정확도 높음 (추천)""#,
            #"description: "최고 정확도 · 느림""#,
            #"description: "중간 속도 · 중간 정확도""#,
            #"description: "빠름 · 정확도 낮음""#
        ]
        for sourceFile in managedSourceFiles {
            let source = try managedSource(sourceFile, root: root)
            for (index, line) in source.components(separatedBy: .newlines).enumerated() {
                guard hangulPattern.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let isComment = trimmed.hasPrefix("//") || trimmed.hasPrefix("///")
                let containsOnlyCommentHangul = line.split(separator: "//", maxSplits: 1).first.map {
                    hangulPattern.firstMatch(in: String($0), range: NSRange($0.startIndex..., in: $0)) == nil
                } ?? false
                assert(isComment || containsOnlyCommentHangul || exactHangulExceptions.contains(trimmed), "Unexpected Hangul literal in \(sourceFile):\(index + 1): \(trimmed)")
            }
        }
    }

    private static func assertIntentionalEnglishProductCopy(
        root: URL,
        catalogStrings: [String: Any]
    ) throws {
        let noteBrowser = try managedSource("Sources/NoteBrowserView.swift", root: root)
        // The Note Browser header no longer has English section titles; the
        // source and model controls speak for themselves (#382).
        assert(!noteBrowser.contains("Text(verbatim: \"Recordings\")"))
        assert(!noteBrowser.contains("Text(verbatim: \"Transcription\")"))
        assert(!noteBrowser.contains("Text(\"Recordings\")"))
        assert(!noteBrowser.contains("Text(\"Transcription\")"))

        // "Recording Overlay" is translated since #630.
        for key in ["Note Browser", "Google Calendar"] {
            let entry = catalogStrings[key] as? [String: Any]
            assert(entry?["shouldTranslate"] as? Bool == false, "Feature name must be an explicit English exception: \(key)")
            let localizations = entry?["localizations"] as? [String: Any]
            for language in ["en", "ko"] {
                let value = (((localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
                assert(value == key, "Feature name must stay English for \(language): \(key)")
            }
        }
    }

    private static func assertRegularSettingsCardTitleCoverage(
        root: URL,
        catalogStrings: [String: Any]
    ) throws {
        let settings = try managedSource("Sources/SettingsView.swift", root: root)
        let pattern = try NSRegularExpression(pattern: #"SettingsCard\(\"((?:\\.|[^\"\\])*)\""#)
        let range = NSRange(settings.startIndex..., in: settings)
        let englishFeatureNames: Set<String> = ["Note Browser", "Google Calendar"]

        for match in pattern.matches(in: settings, range: range) {
            guard let titleRange = Range(match.range(at: 1), in: settings) else { continue }
            let key = String(settings[titleRange])
            assertCatalogTranslations(
                for: key,
                catalogStrings: catalogStrings,
                requiresTranslation: !englishFeatureNames.contains(key)
            )
        }
    }

    private static func extractManagedKeys(root: URL, sourceFiles: [String]) throws -> Set<String> {
        let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("quill-localization-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        var extractionFiles: [String] = []
        for sourceFile in sourceFiles {
            var source = try managedSource(sourceFile, root: root)
            if sourceFile == "Sources/RecordingOverlay.swift" {
                source = source.replacingOccurrences(
                    of: "isStaticQuillName ? String(localized: String.LocalizationValue(name)) : name",
                    with: "isStaticQuillName ? localizedCatalogString(name) : name"
                )
            }
            let outputURL = temporaryDirectory.appendingPathComponent(URL(fileURLWithPath: sourceFile).lastPathComponent)
            try source.write(to: outputURL, atomically: true, encoding: .utf8)
            extractionFiles.append(outputURL.path)
        }

        let process = Process()
        process.currentDirectoryURL = root
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = [
            "xcstringstool", "extract", "--SwiftUI", "--modern-localizable-strings",
            "--output-format", "xcstrings", "-o", temporaryDirectory.path
        ] + extractionFiles
        try process.run()
        process.waitUntilExit()
        assert(process.terminationStatus == 0, "Final managed localization extraction failed")

        let extractedData = try Data(contentsOf: temporaryDirectory.appendingPathComponent("Localizable.xcstrings"))
        let extracted = try JSONSerialization.jsonObject(with: extractedData) as! [String: Any]
        return Set((extracted["strings"] as? [String: Any] ?? [:]).keys)
    }

    private static func managedSource(_ sourceFile: String, root: URL) throws -> String {
        var source = try String(contentsOf: root.appendingPathComponent(sourceFile), encoding: .utf8)
        guard sourceFile == "Sources/SettingsView.swift" else { return source }

        let startMarker = "// localization-exclusion: developer-diagnostics-start"
        let endMarker = "// localization-exclusion: developer-diagnostics-end"
        while let start = source.range(of: startMarker),
              let end = source.range(of: endMarker, range: start.upperBound..<source.endIndex) {
            source.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return source
    }

    private static func catalogKey(forExtractedKey key: String) -> String {
        key.replacingOccurrences(of: "%arg", with: "%@")
    }

    private static func assertCatalogPlaceholderCompatibility(catalogStrings: [String: Any]) throws {
        let placeholderPattern = try NSRegularExpression(pattern: #"%(?:@|d|lld|arg)"#)
        for (key, rawEntry) in catalogStrings {
            let entry = rawEntry as? [String: Any] ?? [:]
            guard entry["shouldTranslate"] as? Bool != false else { continue }
            let localizations = entry["localizations"] as? [String: Any] ?? [:]
            let en = (((localizations["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String) ?? ""
            let ko = (((localizations["ko"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String) ?? ""
            let keyPlaceholders = placeholders(in: key, pattern: placeholderPattern)
            assert(placeholders(in: en, pattern: placeholderPattern) == keyPlaceholders, "English placeholder mismatch for \(key)")
            assert(placeholders(in: ko, pattern: placeholderPattern) == keyPlaceholders, "Korean placeholder mismatch for \(key)")
        }
    }

    private static func placeholders(in value: String, pattern: NSRegularExpression) -> [String] {
        pattern.matches(in: value, range: NSRange(value.startIndex..., in: value)).compactMap {
            Range($0.range, in: value).map { String(value[$0]) }
        }
    }

    private static func assertDeveloperDiagnosticsAreExcluded(catalogStrings: [String: Any]) throws {
        let diagnosticOnlyKeys = [
            "Debug", "Display the update available overlay after dictation finishes.",
            "No Context", "No LLM", "No context captured",
            "No runs yet. Use dictation to populate history.", "Pipeline", "Run Log",
            "Show Meeting Reminder", "Show Update Overlay Now",
            "Show a sample calendar reminder overlay. Turn on Debug Overlay first to preview the recording (wrapping) variant.",
            "Show after dictation", "Show the recording overlay with simulated audio levels.",
            "Stored locally. Only the %@ most recent runs are kept."
        ]
        for key in diagnosticOnlyKeys {
            let entry = catalogStrings[key] as? [String: Any]
            assert(entry == nil || entry?["shouldTranslate"] as? Bool == false, "Developer diagnostic key must not require translations: \(key)")
        }
    }

    private static func assertRepresentativeProductionKoreanTranslations(catalogStrings: [String: Any]) throws {
        for key in [
            "No audio recorded",
            "When enabled, %@ retries or falls back to the literal transcript if post-processing looks like it answered the dictated text instead of cleaning it.",
            "When on, your clipboard manager (Paste, Raycast, Maccy, etc.) records each dictation so you can find it in your recent history. When off, %@ marks dictations transient and your clipboard manager skips them."
        ] {
            guard let entry = catalogStrings[key] as? [String: Any], entry["shouldTranslate"] as? Bool != false else { continue }
            let localizations = entry["localizations"] as? [String: Any]
            let en = (((localizations?["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
            let ko = (((localizations?["ko"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
            assert(en != ko, "Expected Korean production translation for \(key)")
        }
    }

    private static func assertInfoPlistTranslations(root: URL) throws {
        let requiredKeys = ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription"]
        var valuesByLanguage: [String: [String: String]] = [:]
        for language in ["en", "ko"] {
            let url = root.appendingPathComponent("Resources/Localization/\(language).lproj/InfoPlist.strings")
            let values = NSDictionary(contentsOf: url) as? [String: String] ?? [:]
            valuesByLanguage[language] = values
            assert(Set(values.keys) == Set(requiredKeys), "Unexpected InfoPlist.strings keys for \(language)")
            for key in requiredKeys {
                assert(values[key]?.isEmpty == false, "Missing \(language) InfoPlist translation for \(key)")
            }
        }
        for key in requiredKeys {
            assert(valuesByLanguage["en"]?[key] != valuesByLanguage["ko"]?[key], "Expected distinct Korean InfoPlist translation for \(key)")
        }
        // Events go out with their notes through iCloud sync or an allowed
        // AI tool, so no calendar prompt may say they never leave the Mac,
        // including the Info.plist text used when no localization loads.
        let infoPlist = NSDictionary(contentsOf: root.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
        for key in ["NSCalendarsFullAccessUsageDescription", "NSCalendarsUsageDescription"] {
            assert(infoPlist[key] as? String == valuesByLanguage["en"]?[key], "Info.plist \(key) differs from en.lproj")
            let english = valuesByLanguage["en"]?[key] ?? ""
            let korean = valuesByLanguage["ko"]?[key] ?? ""
            assert(english.contains("iCloud sync") && english.contains("AI tool"), "\(key) should name both ways events leave")
            assert(korean.contains("iCloud 동기화") && korean.contains("AI 도구"), "\(key) should name both ways events leave (ko)")
            assert(!english.contains("never leave") && !korean.contains("전송되지 않"), "\(key) must not say events never leave the Mac")
        }
    }

    /// #630: Settings › Appearance and Shortcuts read in Korean, and no
    /// Korean value puts a particle right after the app name, which reads
    /// wrong for one of "Quill" and "Quill Dev".
    private static func testSettingsShortcutAndAppearanceTextIsKorean(_ strings: [String: Any]) throws {
        func korean(_ key: String) -> String? {
            let entry = strings[key] as? [String: Any]
            let ko = (entry?["localizations"] as? [String: Any])?["ko"] as? [String: Any]
            return (ko?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        let keys = [
            "Recording Overlay", "Hold to Talk", "Tap to Toggle", "Cancel Recording", "Paste Again",
            "Disabled", "Record…", "Custom Shortcut", "Record any key combo.", "Saved custom shortcut",
            "Recording shortcut…", "Recorded shortcut", "Press and hold the shortcut you want.",
            "Press Esc or Enter to save.", "Deleting..."
        ]
        for key in keys {
            guard let value = korean(key), !value.isEmpty, value != key else {
                throw TestFailure("No Korean for Settings text \(key)")
            }
        }
        let appNameKeys = [
            "%@ restores the audio state it changed when dictation ends.",
            "When enabled, %@ retries or falls back to the literal transcript if post-processing looks like it answered the dictated text instead of cleaning it.",
            "When on, your clipboard manager (Paste, Raycast, Maccy, etc.) records each dictation so you can find it in your recent history. When off, %@ marks dictations transient and your clipboard manager skips them.",
            "Press to show %@ in Finder. You can also add it with the + button below the list in System Settings.",
            "%@ connects as soon as it’s on."
        ]
        let particleAfterName = try NSRegularExpression(pattern: #"%(\d+\$)?@\s*(이\(가\)|을\(를\)|은\(는\)|와\(과\)|이|가|을|를|은|는)"#)
        for key in appNameKeys {
            guard let value = korean(key), value.contains("@") else {
                throw TestFailure("No Korean naming the app for \(key)")
            }
            let range = NSRange(value.startIndex..., in: value)
            if particleAfterName.firstMatch(in: value, range: range) != nil {
                throw TestFailure("A particle follows the app name in \(key)")
            }
        }
        // #859: a shortcut name reads with no particle and no "키", as Setup
        // writes it ("Fn 🌐 길게 눌러 녹음").
        let shortcutHints = [
            "Hold %@ to dictate": "%@ 길게 눌러 받아쓰기",
            "Tap %@ to dictate": "%@ 탭하여 받아쓰기",
            "Hold %@ or tap %@ to dictate": "%@ 길게 누르거나 %@ 탭하여 받아쓰기"
        ]
        for (key, expected) in shortcutHints where korean(key) != expected {
            throw TestFailure("Unexpected Korean shortcut hint for \(key): \(korean(key) ?? "none")")
        }
    }

    private static func assertCatalogTranslations(
        for key: String,
        catalogStrings: [String: Any],
        requiresTranslation: Bool = false
    ) {
        let entry = catalogStrings[key] as? [String: Any]
        if requiresTranslation {
            assert(entry?["shouldTranslate"] as? Bool != false, "Managed production key is marked non-translatable: \(key)")
        }
        let localizations = entry?["localizations"] as? [String: Any]
        for language in ["en", "ko"] {
            let value = (((localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String)
            assert(!(value ?? "").isEmpty, "Missing Task 5 \(language) translation for \(key)")
        }
    }

    private static func assertAIProcessingBackendErrorTranslations(root: URL) throws {
        let translations = [
            "The cloud AI base URL is invalid.": "클라우드 AI 기본 URL이 올바르지 않아요.",
            "The selected local AI model is unknown.": "선택한 로컬 AI 모델을 찾을 수 없어요.",
            "The local AI runtime is unavailable.": "로컬 AI 런타임을 사용할 수 없어요.",
            "The local AI runtime stopped unexpectedly.": "로컬 AI 런타임이 예기치 않게 중지됐어요."
        ]
        for (english, korean) in translations {
            let englishValue = try localizedValue(key: english, language: "en", root: root)
            let koreanValue = try localizedValue(key: english, language: "ko", root: root)
            assert(englishValue == english)
            assert(koreanValue == korean)
        }
    }

    private static func localizedValue(
        key: String,
        language: String,
        root: URL
    ) throws -> String {
        let localizationRoot = ProcessInfo.processInfo.environment["QUILL_LOCALIZATION_DIR"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("build/localization")
        let url = localizationRoot
            .appendingPathComponent("\(language).lproj/Localizable.strings")
        guard let dictionary = NSDictionary(contentsOf: url) as? [String: String] else {
            throw NSError(domain: "LocalizationResourceTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing compiled strings at \(url.path)"])
        }
        return dictionary[key] ?? key
    }
}
