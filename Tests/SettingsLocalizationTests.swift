import Foundation
import QuillNoteSyncCore

@main
struct SettingsLocalizationTests {
    static func main() throws {
        try testTranscriptionLanguageKeepsCodeAndLocalizesDisplayName()
        try testTranscriptionModelKeepsIdentityAndLocalizesDescription()
        try testNativeWhisperModelKeepsIdentityAndLocalizesDescription()
        try testAudioImportDisplayKeepsModelIDAndLocalizesStaticLabels()
        try testTranscriptionChoiceLabelsShowModelAndMarkLive()
        try testSystemDefaultMicrophoneLabelLocalization()
        try testSettingsSectionTitlePolicy()
        try testGoogleCalendarHealthMessagesLocalizeWithoutChangingDetail()
        try testCalendarReminderLeadTimeUsesLocalizedCopy()
        try testCalendarConnectionsCopyLocalizes()
        try testImportCalendarCopyLocalizes()
        try testRecentlyDeletedCopyLocalizes()
        try testNoteSyncCopyLocalizes()
        try testCalendarSettingsUsesSourceRowsAndSheet()
        try testRecordingOverlaySettingsCopyLocalizes()
        try testModelFirstSettingsCopyLocalizes()
        try testMeetingSummaryCopyLocalizes()
        try testModelDownloadTerminationCopyLocalizes()
        try testCombinedAudioSourceUnavailableReasonsLocalize()
        print("SettingsLocalizationTests passed")
    }

    private static func testTranscriptionLanguageKeepsCodeAndLocalizesDisplayName() throws {
        let korean = TranscriptionLanguage.find(code: "ko")
        let auto = TranscriptionLanguage.auto
        let localizationBundle = try compiledLocalizationBundle()

        assert(auto.code == "auto")
        assert(auto.localizedDisplayName(language: "en", bundle: localizationBundle) == "Auto Detect")
        assert(auto.localizedDisplayName(language: "ko", bundle: localizationBundle) == "자동 감지")
        assert(korean.code == "ko")
        assert(korean.localizedDisplayName(language: "en", bundle: localizationBundle) == "Korean")
        assert(korean.localizedDisplayName(language: "ko", bundle: localizationBundle) == "한국어")
        assert(korean.whisperArgument == "ko")
    }

    private static func testTranscriptionModelKeepsIdentityAndLocalizesDescription() throws {
        let appleSpeech = TranscriptionModel.find(id: "apple-speech")
        let localizationBundle = try compiledLocalizationBundle()

        assert(appleSpeech.id == "apple-speech")
        assert(appleSpeech.cacheDirectoryName == "models--apple-speech")
        assert(appleSpeech.localizedDescription(language: "en", bundle: localizationBundle) == "On-device · Fast")
        assert(appleSpeech.localizedDescription(language: "ko", bundle: localizationBundle) == "온디바이스 · 빠름")
    }

    private static func testNativeWhisperModelKeepsIdentityAndLocalizesDescription() throws {
        let model = NativeWhisperModelCatalog.recommended
        let localizationBundle = try compiledLocalizationBundle()

        assert(model.id == "whisper-large-v3-turbo")
        assert(model.expectedFileName == "ggml-large-v3-turbo.bin")
        assert(model.downloadURL.absoluteString == "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo.bin")
        assert(model.localizedDescription(language: "en", bundle: localizationBundle) == "Fast, accurate transcription on this Mac.")
        assert(model.localizedDescription(language: "ko", bundle: localizationBundle) == "빠르고 정확하게 이 Mac에서 전사해요.")
    }

    /// Every transcription choice lists by model name; the section shows Cloud
    /// or On This Mac, and only live choices carry a marker.
    private static func testTranscriptionChoiceLabelsShowModelAndMarkLive() throws {
        let bundle = try compiledLocalizationBundle()
        func display(_ choice: TranscriptionBackendChoice, subtitle: String?) -> TranscriptionChoiceDisplay {
            TranscriptionChoiceDisplay(
                choice: choice,
                section: "",
                title: "",
                subtitle: subtitle,
                compactLabel: "",
                currentLabel: "",
                isAvailable: true,
                unavailableReason: nil
            )
        }
        let legacy = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
        let cases: [(TranscriptionChoiceDisplay, String, String)] = [
            (display(.apiStandard(modelID: "whisper-large-v3"), subtitle: "whisper-large-v3"),
             "whisper-large-v3", "whisper-large-v3"),
            (display(.apiRealtime(modelID: "gpt-4o-transcribe"), subtitle: "gpt-4o-transcribe"),
             "gpt-4o-transcribe · Realtime", "gpt-4o-transcribe · 실시간"),
            (display(.apiRealtime(modelID: nil), subtitle: "Provider default"),
             "Realtime", "실시간"),
            (display(.nativeWhisper(modelID: "whisper-large-v3-turbo"), subtitle: "Whisper Large v3 Turbo"),
             "Whisper Large v3 Turbo", "Whisper Large v3 Turbo"),
            (display(.localAI(modelID: "gemma-4-e4b-it"), subtitle: "Gemma 4 E4B"),
             "Gemma 4 E4B", "Gemma 4 E4B"),
            (display(.localAI(modelID: "qwen3-asr-0.6b"), subtitle: "Qwen3-ASR 0.6B"),
             "Qwen3-ASR 0.6B", "Qwen3-ASR 0.6B"),
            (display(.appleLive, subtitle: "Apple Speech"),
             "Apple Speech · Realtime", "Apple 음성 인식 · 실시간"),
            (display(.legacyMlxWhisper(model: legacy), subtitle: legacy.displayName),
             "Whisper Medium · Legacy", "Whisper Medium · 레거시")
        ]
        for (display, english, korean) in cases {
            let en = display.localizedCompactLabel(language: "en", bundle: bundle)
            let ko = display.localizedCompactLabel(language: "ko", bundle: bundle)
            precondition(en == english, "en label for \(display.choice.id): \(en)")
            precondition(ko == korean, "ko label for \(display.choice.id): \(ko)")
        }
    }

    private static func testAudioImportDisplayKeepsModelIDAndLocalizesStaticLabels() throws {
        let legacyModel = TranscriptionModel.find(id: "mlx-community/whisper-medium-mlx")
        let options = AudioImportOptions(
            fileExtension: "wav",
            currentChoice: .apiStandard(modelID: "whisper-large-v3"),
            apiStandardModelID: "whisper-large-v3",
            legacyLocalWhisperModels: [legacyModel]
        )
        let display = options.displayRows.first { $0.choice == .apiStandard(modelID: "whisper-large-v3") }!
        let legacyDisplay = options.displayRows.first { $0.choice == .legacyMlxWhisper(model: legacyModel) }!
        let localizationBundle = try compiledLocalizationBundle()

        assert(display.choice.id == "api-standard:whisper-large-v3")
        assert(display.section == "Cloud")
        assert(display.localizedTitle(language: "en", bundle: localizationBundle) == "API Standard")
        assert(display.localizedTitle(language: "ko", bundle: localizationBundle) == "API 표준")
        assert(display.localizedCompactLabel(language: "ko", bundle: localizationBundle) == "whisper-large-v3")
        assert(display.localizedCurrentLabel(language: "en", bundle: localizationBundle) == "Cloud · Standard · whisper-large-v3")
        assert(display.localizedCurrentLabel(language: "ko", bundle: localizationBundle) == "클라우드 · 표준 · whisper-large-v3")

        assert(legacyDisplay.section == "On This Mac")
        assert(legacyDisplay.title == "Legacy mlx-whisper")
        assert(legacyDisplay.localizedCurrentLabel(language: "en", bundle: localizationBundle) == "On This Mac · Legacy · Whisper Medium")
        assert(legacyDisplay.localizedCurrentLabel(language: "ko", bundle: localizationBundle) == "이 Mac에서 · 레거시 · Whisper Medium")
    }

    private static func testSystemDefaultMicrophoneLabelLocalization() throws {
        let bundle = try compiledLocalizationBundle()

        assert(
            localizedCatalogFormat(
                "System Default (%@)",
                "MacBook Air Microphone",
                language: "en",
                bundle: bundle
            ) == "System Default (MacBook Air Microphone)"
        )
        assert(
            localizedCatalogFormat(
                "System Default (%@)",
                "MacBook Air Microphone",
                language: "ko",
                bundle: bundle
            ) == "시스템 기본값 (MacBook Air Microphone)"
        )
    }

    private static func testSettingsSectionTitlePolicy() throws {
        let bundle = try compiledLocalizationBundle()

        for key in ["Note Browser", "Google Calendar"] {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key)
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == key)
        }
        // Translated since #630.
        assert(localizedCatalogString("Recording Overlay", language: "ko", bundle: bundle) == "녹음 오버레이")

        let ordinaryKoreanTitles: [String: String] = [
            "App Appearance": "앱 외관",
            "Meeting Recording Reminders": "회의 녹음 알림",
            "Language": "언어",
            "System Prompt": "시스템 프롬프트",
            "Instruction Guard": "명령 보호",
            "Context Prompt": "컨텍스트 프롬프트",
            "Dictation Shortcuts": "받아쓰기 단축키",
            "Audio During Dictation": "받아쓰기 중 오디오",
            "Clipboard": "클립보드",
            "Voice Macros": "음성 매크로",
            "Sound Volume": "소리 크기",
            "Build": "빌드"
        ]
        for (key, expected) in ordinaryKoreanTitles {
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == expected)
        }
    }

    private static func testGoogleCalendarHealthMessagesLocalizeWithoutChangingDetail() throws {
        let bundle = try compiledLocalizationBundle()
        let detail = "HTTP 503: upstream unavailable"

        assert(
            localizedCatalogString(
                "Google Calendar needs reconnecting. Reconnect to restore meeting reminders and calendar-based note titles.",
                language: "ko",
                bundle: bundle
            ) == "Google Calendar를 다시 연결해야 해요. 회의 알림과 캘린더 기반 노트 제목을 복원하려면 다시 연결하세요."
        )
        assert(
            localizedCatalogFormat(
                "Unable to refresh Google Calendar: %@",
                detail,
                language: "ko",
                bundle: bundle
            ) == "Google Calendar를 새로 고치지 못했어요: \(detail)"
        )
    }

    private static func testCalendarReminderLeadTimeUsesLocalizedCopy() throws {
        let settingsSource = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)

        assert(
            settingsSource.contains(
                "CalendarRecordingReminderScheduler.leadTimeOptionTitle(minutes)"
            )
        )
        assert(!settingsSource.contains("\"\\(minutes) min before\""))
        assert(settingsSource.contains("CalendarRefreshIntervalText.title(minutes)"))
        assert(!settingsSource.contains("\"Every \\(minutes) minutes\""))
        let bundle = try compiledLocalizationBundle()
        assert(CalendarRefreshIntervalText.title(15, language: "ko", bundle: bundle) == "15분마다")
        assert(CalendarRefreshIntervalText.title(60, language: "ko", bundle: bundle) == "1시간마다")
        assert(CalendarRefreshIntervalText.title(15, language: "en", bundle: bundle) == "Every 15 minutes")
        assert(localizedCatalogString("Offline", language: "ko", bundle: bundle) == "오프라인")
        // Offline reads like the other states: status · last checked · account.
        assert(settingsSource.contains("Label(\"Offline\", systemImage: \"wifi.slash\")"))
        assert(!settingsSource.contains("Checks again when you're online"))
        // The tab reads Google only when it hasn't yet.
        assert(settingsSource.contains("appState.loadGoogleCalendarsIfNeeded()"))
        // An Apple-only change reuses the Google events it already has.
        let appStateSource = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        assert(appStateSource.contains("scheduleCalendarRecordingReminderRefresh(reusingGoogleEvents: true)"))
    }

    private static func testCalendarConnectionsCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Calendar Connections": "캘린더 연결",
            "Events from connected calendars fill meeting reminders and note titles and attendees. An event leaves your Mac only with its note: to your own iCloud when iCloud sync is on, or to an AI tool you allow in Settings › AI Tools.": "연결한 캘린더의 일정으로 회의 알림과 노트 제목·참석자를 채워요. iCloud 동기화를 켜거나 설정 › AI 도구에서 도구를 허용하면, 노트에 연결된 일정도 노트와 함께 본인 iCloud나 그 도구로 전달돼요.",
            "Apple Calendar": "Apple 캘린더",
            "Use events from the Mac Calendar app": "Mac 캘린더 앱의 일정 사용",
            "Calendar access is off": "캘린더 접근이 꺼져 있어요",
            "Ask Again": "다시 요청",
            "Ask again, or turn on Quill in System Settings › Privacy & Security › Calendars.": "다시 요청하거나, 시스템 설정 › 개인정보 보호 및 보안 › 캘린더에서 Quill을 켜 주세요.",
            "Open System Settings": "시스템 설정 열기",
            "Choose Calendars…": "캘린더 선택…",
            "Reload Calendars": "캘린더 목록 다시 읽기",
            "Choose Google Calendars": "Google 캘린더 선택",
            "Choose Apple Calendars": "Apple 캘린더 선택",
            "Calendars from accounts added to the Mac Calendar app. Quill only reads events from calendars you select.": "Mac 캘린더 앱에 추가된 계정의 캘린더예요. Quill은 선택한 캘린더의 일정만 읽어요.",
            "Calendars from your Google account may also come through Google Calendar. Matching events are used once.": "Google 계정 캘린더는 Google 캘린더 연결에서도 읽을 수 있어요. 같은 일정은 한 번만 사용해요.",
            "No calendars found in the Mac Calendar app.": "Mac 캘린더 앱에 캘린더가 없어요.",
            "Choose calendars to use": "사용할 캘린더를 선택하세요",
            "Connect a calendar first.": "먼저 캘린더를 연결하세요.",
            "Choose at least one calendar to use.": "사용할 캘린더를 하나 이상 선택하세요.",
            "Turn on the switch next to %@": "목록에서 %@ 옆 스위치를 켜 주세요",
            "%@ connects as soon as it’s on.": "켜면 %@ 앱이 바로 연결돼요.",
            "More": "더 보기",
            "Last checked %@": "마지막 확인 %@",
            "%@, %@ and %lld more": "%@, %@ 외 %lld개",
            // Several Google accounts (#929).
            "Add Google Account…": "Google 계정 추가…",
            "Finish signing in to Google in your browser": "브라우저에서 Google 로그인을 마쳐 주세요",
            "%@ is already connected. Quill refreshed its sign-in.": "%@는 이미 연결돼 있어요. 로그인 정보를 새로 고쳤어요.",
            "New account": "새 계정"
        ]
        for (key, ko) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key, "Missing en for \(key)")
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == ko, "Unexpected ko for \(key)")
        }
    }

    /// Settings shows one row per source and moves calendar checkboxes into
    /// a selection sheet; denied Calendar access opens the switch guide.
    private static func testCalendarSettingsUsesSourceRowsAndSheet() throws {
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        assert(settings.contains("SettingsCard(\"Calendar Connections\""))
        assert(!settings.contains("SettingsCard(\"Google Calendar\""))
        assert(settings.contains("CalendarSelectionSheet(\n                provider: provider,"))
        assert(settings.contains("appState.guidePermission(.calendars)"))
        assert(settings.contains("appState.connectAppleCalendar()"))
        assert(settings.contains("checkedAt: account.health.checkedAt"))
        assert(!settings.contains("localizedCatalogString(\"Mac Calendar app\")"))
        assert(settings.contains("CalendarSelectionSummary.names("))
        assert(settings.contains("checkedAt: appState.appleCalendarLastCheckedAt"))
        // Both rows use the same "Connected · account (calendars)" line.
        assert(!settings.contains("\"Connected · Last checked"))
        assert(settings.contains("appState.appleCalendarLastCheckedAt"))
        assert(!settings.contains("\"Connected · Not checked yet\""))
        assert(settings.contains("!appState.hasSelectedCalendarSource"))
        assert(!settings.contains("\"Connect Google Calendar first.\""))
        // Google's Connect and Cancel are literal keys, which SwiftUI
        // looks up; a String title would show in English in Korean (#929).
        assert(settings.contains("Button(\"Connect\")"))
        assert(settings.contains("Button(\"Cancel\")"))
        assert(!settings.contains("Button(connectionControls.primaryActionTitle)"))
        assert(settings.contains("Image(systemName: \"applelogo\")"))
        assert(settings.contains("GoogleLogoMark()"))
        let calendarSettings = settings.components(separatedBy: "struct CalendarSettingsView: View")[1]
            .components(separatedBy: "struct CalendarSelectionSheet")[0]
        assert(calendarSettings.components(separatedBy: "Image(systemName: \"arrow.clockwise\")").count - 1 == 2, "each source row has a refresh button")
    }

    private static func testNoteSyncCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "iCloud Sync": "iCloud 동기화",
            "Sync": "동기화",
            "Where should notes sync?": "어디로 동기화할까요?",
            "Sign in with Google and Turn On": "Google로 로그인하고 켜기",
            "Turn Off and Delete from Google Drive": "끄고 Google Drive에서도 지우기",
            "Google Drive storage is full, so uploads are paused": "Google Drive 저장 공간이 부족해서 올리기를 멈췄어요",
            "Sync this Mac's notes with iCloud": "이 Mac의 노트를 iCloud로 동기화",
            "Keeps your notes the same on your devices with this iCloud account.": "같은 iCloud 계정의 다른 기기와 노트를 맞춰요.",
            "Sync Now": "지금 동기화",
            "1 note": "노트 1개",
            "%lld notes": "노트 %lld개",
            "Off": "끔",
            "Checking iCloud…": "iCloud 확인 중…",
            NoteSyncTraffic.uploadingKey: "올리는 중 %lld개",
            NoteSyncTraffic.downloadingKey: "받는 중 %lld개",
            "Paused · Syncs again when you're online": "잠시 멈춤 · 인터넷에 연결되면 이어서 맞춰요",
            "Notes on this Mac still work as usual.": "노트는 이 Mac에서 그대로 쓸 수 있어요.",
            "iCloud storage is full, so uploads are paused": "iCloud 저장 공간이 부족해서 올리기를 멈췄어요",
            "Some notes are still only on this Mac. Uploading continues when there's space.": "일부 노트가 아직 이 Mac에만 있어요. 공간이 생기면 이어서 올려요.",
            "Manage iCloud Storage…": "iCloud 저장 공간 관리…",
            "Sync stopped because the iCloud account changed": "iCloud 계정이 바뀌어서 동기화를 멈췄어요",
            "Your notes weren't deleted. Turn sync on again to continue with the new account.": "노트는 지우지 않았어요. 새 계정으로 이어 가려면 스위치를 다시 켜 주세요.",
            "Sync stopped because you signed out of iCloud": "iCloud에서 로그아웃해서 동기화를 멈췄어요",
            "Your notes weren't deleted. Sign in to iCloud, then turn sync on again.": "노트는 지우지 않았어요. iCloud에 로그인한 뒤 스위치를 다시 켜 주세요.",
            "iCloud data was deleted from another device, so sync stopped": "다른 기기에서 iCloud 데이터를 지워서 동기화를 멈췄어요",
            "Notes on this Mac weren't deleted.": "이 Mac의 노트는 지우지 않았어요.",
            "iCloud sync needs macOS 14 or later": "iCloud 동기화는 macOS 14 이상에서 쓸 수 있어요",
            "This build doesn't support iCloud sync": "이 빌드는 iCloud 동기화를 지원하지 않아요",
            "Turn on iCloud sync?": "iCloud 동기화를 켤까요?",
            "Upload 1 note from this Mac to iCloud. Notes from your other devices download too, and the lists merge into one.": "이 Mac의 노트 1개를 iCloud에 올려요. 다른 기기에서 올린 노트도 받아서 하나의 목록으로 합쳐요.",
            "Upload %lld notes from this Mac to iCloud. Notes from your other devices download too, and the lists merge into one.": "이 Mac의 노트 %lld개를 iCloud에 올려요. 다른 기기에서 올린 노트도 받아서 하나의 목록으로 합쳐요.",
            "Screenshots, window titles, selected text, and AI instructions aren't uploaded.": "스크린샷, 창 제목, 선택했던 텍스트, AI 지시문은 올리지 않아요.",
            "Turn On and Upload": "켜고 올리기",
            "Turn off iCloud sync?": "iCloud 동기화를 끌까요?",
            "Notes on this Mac stay. Turn Off Sync keeps notes in iCloud for your other devices. Turn Off and Delete from iCloud deletes all Quill data in iCloud: sync stops on every device, and each device keeps its notes.": "이 Mac의 노트는 그대로 남아요. 동기화만 끄면 iCloud의 노트는 다른 기기를 위해 남겨 둬요. 끄고 iCloud에서도 지우면 iCloud의 Quill 데이터를 모두 지워요. 모든 기기의 동기화가 멈추고, 각 기기의 노트는 남아요.",
            "Turn Off Sync": "동기화만 끄기",
            "Turn Off and Delete from iCloud": "끄고 iCloud에서도 지우기",
            "Couldn't delete from iCloud": "iCloud에서 지우지 못했어요",
            "Couldn't turn on iCloud sync": "iCloud 동기화를 켜지 못했어요",
            "%lld notes and %@ of audio will upload.": "노트 %lld개와 오디오 %@가 올라가요.",
            "Choose the same place on your other devices.": "다른 기기에서도 같은 곳을 골라 주세요.",
            "It can be downloaded once the device that recorded it uploads it to iCloud.": "녹음한 기기에서 iCloud로 올리면 받을 수 있어요.",
            "Waiting for upload": "업로드 대기 중",
            "Sync off": "동기화 꺼짐",
            "Turn on sync to download this audio.": "이 오디오를 받으려면 동기화를 켜 주세요.",
            "Connect to the internet to download this audio.": "이 오디오를 받으려면 인터넷에 연결해 주세요.",
            "Couldn't download this audio. Try again.": "오디오를 받지 못했어요. 다시 시도해 주세요.",
            "Download Audio": "오디오 받기",
            "Stop Download": "받기 중지",
            "The recording is downloaded from iCloud before it's saved.": "녹음 파일을 iCloud에서 받은 뒤 저장해요.",
            NoteAudioICloudDeleteCopy.titleOneFormatKey: "녹음 1개(약 %@)가 iCloud에만 있어요",
            NoteAudioICloudDeleteCopy.titleManyFormatKey: "녹음 %lld개(약 %@)가 iCloud에만 있어요",
            NoteAudioICloudDeleteCopy.messageKey: "iCloud에서 지우면 이 기기에서는 다시 받을 수 없어요. 먼저 받아 두면 이 기기에 남아요. 전사문과 요약은 어느 쪽이든 그대로 남아요.",
            NoteAudioICloudDeleteCopy.downloadThenDeleteKey: "받은 뒤 지우기",
            NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey: "녹음 없이 지우기",
            NoteAudioICloudDeleteCopy.progressFormatKey: "iCloud에서 녹음 받는 중 · %lld/%lld",
            NoteAudioICloudDeleteCopy.progressDetailKey: "녹음을 모두 이 기기에 받기 전에는 iCloud에서 아무것도 지우지 않아요.",
            NoteAudioICloudDeleteCopy.notEnoughSpaceTitleKey: "녹음을 받을 공간이 부족해요",
            NoteAudioICloudDeleteCopy.notEnoughSpaceMessageFormatKey: "이 기기에서 %@를 더 비운 뒤 다시 시도해 주세요. iCloud에서는 아무것도 지우지 않았어요.",
            NoteAudioICloudDeleteCopy.downloadFailedTitleKey: "녹음을 모두 받지 못했어요",
            NoteAudioICloudDeleteCopy.downloadFailedMessageKey: "iCloud에서는 아무것도 지우지 않았어요. 이미 받은 녹음은 이 기기에 남아요. 인터넷 연결을 확인하고 다시 시도해 주세요.",
            NoteAudioICloudDeleteCopy.cannotCheckTitleKey: "iCloud의 녹음을 확인하지 못했어요",
            NoteAudioICloudDeleteCopy.cannotCheckMessageKey: "iCloud에만 있는 녹음을 확인하지 못해서 아무것도 지우지 않았어요.",
            NoteAudioICloudDeleteCopy.syncPausedTitleKey: "동기화가 일시 중지된 동안에는 녹음을 받을 수 없어요",
            NoteAudioICloudDeleteCopy.syncPausedMessageKey: "iCloud에서는 아무것도 지우지 않았어요. 위의 동기화 상태를 확인한 뒤 다시 시도해 주세요.",
            "Check your internet connection and try again. Sync is still off.": "인터넷 연결을 확인하고 다시 시도해 주세요. 동기화는 꺼진 상태예요.",
            "Check your iCloud account in System Settings, then try again.": "시스템 설정에서 iCloud 계정을 확인한 뒤 다시 시도해 주세요.",
            "Notes can't sync right now. If history recovery is running, try again after it finishes.": "지금은 노트를 동기화할 수 없어요. 기록 복구 중이라면 끝난 뒤 다시 시도해 주세요.",
            "Check your internet connection and try again. Sync is still on.": "인터넷 연결을 확인하고 다시 시도해 주세요. 동기화는 아직 켜져 있어요.",
            "Turn off iCloud sync to clear history.": "기록을 지우려면 iCloud 동기화를 먼저 꺼 주세요."
        ]
        for (key, ko) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key, "Missing en for \(key)")
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == ko, "Unexpected ko for \(key)")
        }
        let orderedTabs = SettingsTab.orderedCases
        let calendarIndex = orderedTabs.firstIndex(of: .calendar)!
        assert(orderedTabs[calendarIndex + 1] == .sync, "the iCloud Sync tab comes right after Calendar")
        assert(SettingsTab.sync.title == "Sync" && SettingsTab.sync.icon == "arrow.triangle.2.circlepath")
        // #528: AI Tools comes right after iCloud Sync.
        assert(orderedTabs[calendarIndex + 2] == .aiTools)
        assert(SettingsTab.aiTools.title == "AI Tools" && SettingsTab.aiTools.icon == "link")
        assert(localizedCatalogString("AI Tools", language: "ko", bundle: bundle) == "AI 도구")
        assert(localizedCatalogString("Allow AI tools like Claude Code to connect to Quill", language: "ko", bundle: bundle) == "Claude Code 같은 AI 도구가 Quill에 연결하도록 허용")
        // Turning on is shared with setup (#1029).
        let view = try String(contentsOfFile: "Sources/SyncSettingsView.swift", encoding: .utf8)
            + String(contentsOfFile: "Sources/SyncTurnOn.swift", encoding: .utf8)
        assert(localizedCatalogString("Just now", language: "ko", bundle: bundle) == "방금")
        // A sync that just finished reads "Just now", never "in 0 seconds",
        // and later times stay in the same language as "Just now".
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (language, justNow) in [("en", "Just now"), ("ko", "방금")] {
            let text = { (offset: TimeInterval) in
                NoteSyncStatusText.relativeTime(now.addingTimeInterval(offset), now: now, language: language, bundle: bundle)
            }
            assert(text(0) == justNow && text(-59) == justNow)
            // A clock set back must not read "in 10 minutes".
            assert(text(600) == justNow)
        }
        let threeMinutesKo = NoteSyncStatusText.relativeTime(now.addingTimeInterval(-180), now: now, language: "ko", bundle: bundle)
        assert(threeMinutesKo.contains("3") && threeMinutesKo.contains("분"), threeMinutesKo)
        let threeMinutesEn = NoteSyncStatusText.relativeTime(now.addingTimeInterval(-180), now: now, language: "en", bundle: bundle)
        assert(threeMinutesEn.contains("3") && threeMinutesEn.contains("min"), threeMinutesEn)
        // The shared rule (#283) follows the locale it's given, not the
        // system's: the same date reads in Korean and in English.
        let sharedKo = NoteSyncStatusPresentation.relativeTime(
            now.addingTimeInterval(-180), now: now, locale: Locale(identifier: "ko"), justNow: "방금"
        )
        assert(sharedKo == threeMinutesKo, sharedKo)
        let sharedEn = NoteSyncStatusPresentation.relativeTime(
            now.addingTimeInterval(-180), now: now, locale: Locale(identifier: "en"), justNow: "Just now"
        )
        assert(sharedEn == threeMinutesEn, sharedEn)
        assert(NoteSyncStatusPresentation.relativeTime(now, now: now, locale: Locale(identifier: "en"), justNow: "J") == "J")
        // A full iCloud outranks an account to look at, which outranks
        // being offline, on the Mac and the iPhone alike (#283).
        assert(NoteSyncProblem.mostUrgent(storageFull: true, accountNeedsAttention: true, offline: true) == .storageFull)
        assert(NoteSyncProblem.mostUrgent(storageFull: false, accountNeedsAttention: true, offline: true) == .accountNeedsAttention)
        assert(NoteSyncProblem.mostUrgent(storageFull: false, accountNeedsAttention: false, offline: true) == .offline)
        assert(NoteSyncProblem.mostUrgent(storageFull: false, accountNeedsAttention: false, offline: false) == nil)
        assert(NoteSyncProblem.storageFull.outranks(.accountNeedsAttention))
        assert(NoteSyncProblem.accountNeedsAttention.outranks(.offline))
        assert(!NoteSyncProblem.offline.outranks(.storageFull) && !NoteSyncProblem.offline.outranks(.offline))
        // One fixed order on both apps (decision y2): storage > account >
        // offline > failed notes > Wi-Fi > syncing > fetch failure > up to date.
        func line(
            account: Bool = false, online: Bool = true, full: Bool = false, failing: Int = 0, wifi: Int = 0,
            up: Int = 0, down: Int = 0, working: Bool = false, fetch: NoteSyncLine.FetchFailure? = nil, moved: Bool = false
        ) -> NoteSyncLine {
            NoteSyncLine.make(
                accountNeedsAttention: account, isOnline: online, isStorageFull: full, failingNotes: failing,
                waitingForWiFi: wifi, pendingUploads: up, pendingDownloads: down, isWorking: working, fetchFailure: fetch,
                uploadsMovedSinceFetchFailure: moved, lastSynced: now
            )
        }
        precondition(line(account: true, online: false, full: true, failing: 2) == .storageFull)
        precondition(line(account: true, online: false, failing: 2) == .accountNeedsAttention)
        precondition(line(online: false, failing: 2, up: 3) == .offline)
        precondition(line(failing: 2, wifi: 1, up: 3) == .notesFailed(2))
        precondition(line(wifi: 1, up: 3) == .waitingForWiFi(1))
        precondition(line(up: 3, down: 1, fetch: .network, moved: true) == .syncing(.init(up: 3, down: 1)))
        precondition(line(up: 3, fetch: .network) == .couldNotReachICloud)
        precondition(line(down: 3, fetch: .network, moved: true) == .couldNotReachICloud)
        // A new device that only receives never reads as uploading (#1032).
        precondition(line(down: 24) == .syncing(.init(up: 0, down: 24)))
        precondition(NoteSyncTraffic(up: 0, down: 24).text == "↓24" && NoteSyncTraffic(up: 2, down: 5).text == "↑2 ↓5")
        precondition(NoteSyncTraffic(up: 2, down: 5).spokenParts.map(\.copyKey) == NoteSyncTraffic.allCopyKeys)
        // Working before a count is known: the spinner alone.
        precondition(line(working: true) == .syncing(.init(up: 0, down: 0)) && NoteSyncTraffic(up: 0, down: 0).text.isEmpty)
        precondition(line(fetch: .other) == .couldNotSync)
        precondition(line(fetch: .account) == .accountNeedsAttention)
        precondition(line() == .upToDate(now))
        // Decision y1: offline is a grey line, not a warning.
        precondition(!NoteSyncLine.offline.isWarning && NoteSyncLine.notesFailed(1).isWarning)
        // Each shared copy key is in this app's catalog and is what the
        // status line shows.
        let problemKo: [NoteSyncProblem: String] = [
            .storageFull: "iCloud 저장 공간이 부족해서 올리기를 멈췄어요",
            .accountNeedsAttention: "iCloud 계정 확인 필요",
            .offline: "잠시 멈춤 · 인터넷에 연결되면 이어서 맞춰요",
        ]
        for problem in NoteSyncProblem.allCases {
            assert(localizedCatalogString(problem.copyKey, language: "ko", bundle: bundle) == problemKo[problem], problem.copyKey)
            assert(view.contains("Text(\"\(problem.copyKey)\")"), problem.copyKey)
        }
        assert(NoteSyncStatusPresentation.justNowKey == "Just now")
        // The line refreshes while Settings stays open.
        assert(view.contains("NoteSyncStatusText.relativeTime(date, now: context.date)"))
        assert(view.contains("TimelineView(.periodic(from: .now, by: 30))"))
        // Turning on waits for iCloud and says so when it can't be reached.
        // The alert names the place that was tried, not the one restored.
        assert(view.contains("return await controller.turnOn(prepare: { try change.prepare() }, undo: { change.undo() })"))
        assert(view.contains("failedPlace = destination\n                turnOnFailure = failure"))
        assert(view.contains(".alert(model.failedOnDrive ? \"Couldn't turn on Google Drive sync\" : \"Couldn't turn on iCloud sync\", isPresented: isShowingTurnOnFailure)"))
        // The counts read in words (#1032), and the row draws them with the
        // spinner, or the last sync's time with Sync Now: no progress bar,
        // no "Up to date", no middle dots.
        let traffic = NoteSyncTraffic(up: 2, down: 5)
        assert(NoteSyncStatusText.spoken(traffic, language: "en", bundle: bundle) == "Uploading 2, Downloading 5")
        assert(NoteSyncStatusText.spoken(traffic, language: "ko", bundle: bundle) == "올리는 중 2개, 받는 중 5개")
        assert(NoteSyncStatusText.spoken(NoteSyncTraffic(up: 0, down: 5), language: "ko", bundle: bundle) == "받는 중 5개")
        assert(view.contains("switch controller.line(downloading: downloader.downloadingNotes) {"))
        // Without a pass running, Sync Now stays beside the count.
        assert(view.contains("if controller.isPassRunning {\n                    ProgressView()"))
        assert(view.contains("Text(verbatim: traffic.text)") && view.contains("Text(verbatim: NoteSyncStatusText.spoken(traffic))"))
        assert(!view.contains("Up to date") && !view.contains("\"Uploading") && !view.contains("Text(verbatim: \"·"))
        // The switch already says off; while sync is off, why it stopped sits
        // beside the title, dropping below it when the line is too narrow.
        assert(view.contains("case .off, .starting, .uploading, .upToDate:\n            EmptyView()"))
        assert(view.contains("ViewThatFits(in: .horizontal) {\n                        HStack(alignment: .firstTextBaseline, spacing: 8) {\n                            title\n                            if !showsPlace { statusLine }\n                        }"))
        // On, the card is the status line and Sync Now; what goes to iCloud
        // is said once, when turning on. Off, one line says what it does.
        assert(!view.contains("Screenshots and window details stay on this Mac."))
        assert(view.contains("Text(\"Keeps your notes the same on your devices.\")"))
        // Turning on asks where (#1007): iCloud turns on at once, Google
        // Drive signs in first; the place picks the engine.
        assert(view.contains("Text(\"Where should notes sync?\")"))
        assert(view.contains("Button(turningOn.chosenPlace == .googleDrive ? \"Sign in with Google and Turn On\" : \"Turn On and Upload\")"))
        assert(view.contains("await controller.syncNow()"))
        assert(view.contains(".help(\"Sync Now\")"))
        assert(view.contains("Button(usesDrive ? \"Turn Off and Delete from Google Drive\" : \"Turn Off and Delete from iCloud\", role: .destructive) {\n                deleteFromICloudPressed()"))
        // Recordings only in iCloud: a second prompt offers to download them
        // first (the default), or to delete without them, as before.
        assert(view.contains("NoteAudioICloudDeleteCopy.downloadThenDeleteKey"))
        assert(view.contains("Button(localizedCatalogString(NoteAudioICloudDeleteCopy.downloadThenDeleteKey)) {\n                Task { @MainActor in await downloadThenDelete.run() }\n            }\n            .keyboardShortcut(.defaultAction)"))
        // The prompt reads the list again when the button is pressed, and
        // decides from that fresh read.
        assert(view.contains("private func deleteFromICloudPressed() {\n        audioOnlyInICloud = controller.recordingsOnlyInICloud\n        if let recordings = audioOnlyInICloud, !recordings.isEmpty {"))
        // With none listed here, iCloud is asked first where it can be
        // (#839); a recording the check finds brings the same prompt.
        assert(view.contains("} else if audioOnlyInICloud != nil, controller.canCheckRecordingsInICloud {\n            Task { @MainActor in await downloadThenDelete.run(asksBeforeDownloading: true) }\n        } else {\n            turnOff(deleteFromICloud: true)"))
        assert(view.contains("case .foundRecordings?:"))
        // A check that keeps failing still leaves a way to delete.
        assert(view.contains("} else if downloadThenDelete.notice == .cannotCheck {\n                Button(localizedCatalogString(NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey), role: .destructive) {"))
        assert(view.contains("turnsOffAfterDownloads ? NoteAudioTurnOffCopy.cannotCheckTitleKey : deleteCopy.cannotCheckTitleKey"))
        // The delete's recording copy names the place sync goes (#1007).
        assert(view.contains("private var deleteCopy: NoteAudioPlaceDeleteCopy { usesDrive ? .googleDrive : .iCloud }"))
        // Turn Off Sync asks to download recordings that aren't here first,
        // when a running sync can download them (#1007).
        assert(view.contains("Button(\"Turn Off Sync\") {\n                turnOffPressed()"))
        assert(view.contains("guard let recordings = audioOnlyInICloud, !recordings.isEmpty, controller.canConfirmAudioInICloud else {\n            turnOff(deleteFromICloud: false)"))
        assert(view.contains("if await downloadThenDelete.run(then: .turnOff) == .turnedOff {"))
        // No Optimize Storage row where sync can't be turned on at all. It
        // sits in its own Storage card on the same page, greyed with its
        // switch while sync is off.
        assert(view.contains("if controller.unavailableReason == nil {\n                SettingsCard(\"Storage\", icon: \"internaldrive\") {\n                    optimizeStorageRow"))
        assert(view.contains(".foregroundStyle(controller.isEnabled ? .primary : .secondary)"))
        assert(view.contains("Button(localizedCatalogString(NoteAudioICloudDeleteCopy.deleteWithoutRecordingsKey), role: .destructive) {\n                turnOff(deleteFromICloud: true)\n            }"))
        assert(!view.contains("notes have audio in iCloud that isn't on this Mac"))
        // Sync paused with nothing to download with (#838) says so, in the
        // same alert as the other notices; the default button stays.
        assert(view.contains("case .notEnoughSpace?, .downloadFailed?, .cannotCheck?, .syncPaused?:"))
        assert(view.contains("case .syncPaused?:\n            return localizedCatalogString(NoteAudioICloudDeleteCopy.syncPausedTitleKey)"))
        assert(view.contains("return localizedCatalogString(turnsOff ? NoteAudioTurnOffCopy.syncPausedMessageKey : deleteCopy.syncPausedMessageKey)"))
        // The confirmations say how much audio goes up, and what deleting
        // from iCloud would lose.
        assert(view.contains("(turnOnSummary + Text(verbatim: \" \") + Text(\"Choose the same place on your other devices.\"))"))
        // What is stored shows where the place is chosen: turning on is the
        // consent (#530), with every field the privacy policy lists.
        assert(view.contains("SyncTurnOnDisclosure(model: turningOn, place: turningOn.chosenPlace)"))
        assert(view.contains("Text(place == .googleDrive ? Self.driveCalendarDisclosure : ConnectionsChoices.iCloudCalendarDisclosure)"))
        // Turning the switch off cancels the choice, and a sign-in.
        assert(view.contains("get: { controller.isEnabled || turningOn.isChoosingPlace || turningOn.isStartingSync },"))
        assert(view.contains("} else if turningOn.isChoosingPlace {\n                    turningOn.cancelChoosing()"))
        assert(view.contains("func cancelChoosing() {\n        signIn?.cancel()"))
        assert(view.contains("stillCounts: { signInAttempt == attempt && isChoosingPlace && canMoveNow() }"))
        // Both disclosures name every field the privacy policy lists, in
        // English and Korean.
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Resources/Localization/Localizable.xcstrings"))) as? [String: Any]
        let strings = catalog?["strings"] as? [String: Any] ?? [:]
        let disclosures = [
            "Calendar events matched to notes (title, times, calendar and event IDs (a Google calendar ID can be an email address), your calendar account's email, and each attendee's name, email, response, and whether they're optional or you) are stored in your private iCloud too.",
            "Calendar events matched to notes (title, times, calendar and event IDs (a Google calendar ID can be an email address), your calendar account's email, and each attendee's name, email, response, and whether they're optional or you) are stored in your Google Drive too, in a folder only Quill can open.",
        ]
        let connections = try String(contentsOfFile: "Sources/ConnectionsChoicesView.swift", encoding: .utf8)
        for key in disclosures {
            assert(view.contains(key) || connections.contains(key), key)
            let ko = ((((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?["ko"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? ""
            for field in ["제목", "시간", "일정 ID", "이메일 주소", "캘린더 계정 이메일", "참석자별 이름·이메일·응답", "선택 참석·본인 여부"] {
                assert(ko.contains(field), "\(field) in the Korean disclosure")
            }
        }
        assert(view.contains("Text(\"Screenshots, window titles, selected text, and AI instructions aren't uploaded.\")"))
        // Turning the switch off cancels; no Cancel button in the choice.
        assert(!view.contains("Button(\"Cancel\") { cancelChoosing() }"))
        assert(view.contains("each device keeps its notes.\")) + audioOnlyInICloudText"))
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        assert(settings.contains("case .sync:\n                    SyncSettingsView()"))
    }

    private static func testRecentlyDeletedCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Recently Deleted Notes": "최근 삭제된 노트",
            "Recently Deleted": "최근 삭제",
            "Archive and Open Recently Deleted": "보관하고 최근 삭제 열기",
            "Archive old history and open Recently Deleted?": "이전 기록을 보관하고 최근 삭제를 열까요?",
            "Deleted notes stay here for 30 days, then they're removed for good.": "지운 노트는 30일 동안 여기 남아요. 그 뒤에는 완전히 지워져요.",
            "No recently deleted notes": "최근 삭제된 노트가 없어요",
            "Restore": "복구",
            "Delete Now": "지금 삭제",
            "Restored": "복구했어요",
            "Open Note": "노트 열기",
            "%lld days left": "%lld일 남음",
            "1 day left": "1일 남음",
            "Delete this note now?": "이 노트를 바로 삭제할까요?",
            "Its audio and transcript are removed too. This can't be undone.": "오디오와 전사문도 함께 지워져요. 되돌릴 수 없어요."
        ]
        for (key, ko) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key, "Missing en for \(key)")
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == ko, "Unexpected ko for \(key)")
        }
        let recovery = try String(contentsOfFile: "Sources/HistoryRecoveryView.swift", encoding: .utf8)
        assert(recovery.contains("RecentlyDeletedNotesSection()"))
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        assert(!settings.contains("tab != .recovery ||"), "Recovery is always listed, so Recently Deleted is reachable")
        assert(!settings.contains("case .recovery where"), "Recovery always shows its own page")
        assert(!recovery.contains("Text(\"No Recovery Snapshots\")"), "no empty snapshot block above the deleted notes")
        let section = try String(contentsOfFile: "Sources/RecentlyDeletedNotesSection.swift", encoding: .utf8)
        assert(section.contains("appState.restoreRecentlyDeletedNote(id:"))
        assert(section.contains("appState.deleteRecentlyDeletedNoteNow(id:"))
        // Delete All deletes the notes listed when it was pressed (#579).
        assert(section.contains("pendingDeleteAllIDs = appState.recentlyDeletedNotes.map(\\.id)"))
        assert(section.contains("appState.deleteRecentlyDeletedNotesNow(ids: pendingDeleteAllIDs)"))
        assert(section.contains("appState.purgeExpiredRecentlyDeletedNotes()"))
        assert(section.contains("days == 1"), "one day left uses the singular string")
        assert(!section.contains("restoredIDs.values"), "restored rows keep their order")
        let browser = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        assert(browser.contains("appState.noteBrowserOpenRequest"))
    }

    private static func testImportCalendarCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Calendar Event": "캘린더 일정",
            "No event": "일정 없음",
            "The title comes from the first line of the transcript": "전사문 첫 줄로 제목을 정해요",
            "Suggested": "추천",
            "Loading events…": "일정을 불러오는 중…",
            "Some calendars couldn't be loaded.": "일부 캘린더를 불러오지 못했어요.",
            "No recording time in this file; choose the date": "녹음 시각이 없어 날짜를 직접 골라 주세요",
            "Connect a calendar to add the meeting title and attendees.": "캘린더를 연결하면 회의 제목과 참석자를 붙일 수 있어요.",
            "Calendar Settings…": "캘린더 설정…",
            "%lld attendees": "참석자 %lld명",
            "Title: %@": "제목 “%@”"
        ]
        for (key, ko) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key, "Missing en for \(key)")
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == ko, "Unexpected ko for \(key)")
        }
        let browser = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        assert(browser.contains("AudioImportCalendarSection("))
        assert(browser.contains("calendarEvent: calendarModel.isLoading ? nil : calendarModel.selectedEvent"))
        let section = try String(contentsOfFile: "Sources/AudioImportCalendarSection.swift", encoding: .utf8)
        assert(section.contains("DatePicker(") && section.contains(".datePickerStyle(.graphical)"))
        assert(section.contains("appState.openCalendarSettings()"))
        assert(!section.contains("in: ...Date()") && !section.contains("in: Date()..."), "any past or future date")
    }

    private static func testRecordingOverlaySettingsCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Notch-side menu-bar overlay": "노치 양옆 메뉴 막대 오버레이",
            "Centered drop-down pill": "중앙 드롭다운 필",
            "Waveform display": "파형 표시",
            "Waveform only": "파형만 표시",
            "Show elapsed time on hover": "포인터를 올리면 경과 시간 표시",
            "Show elapsed time instead of waveform": "파형 대신 경과 시간 표시",
            "Selected": "선택됨",
            "Not selected": "선택되지 않음"
        ]
        for (key, value) in expected {
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == value)
        }
    }

    private static func testModelFirstSettingsCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Cloud Provider": "클라우드 공급자",
            "Cloud models use this shared OpenAI-compatible provider.": "클라우드 모델은 이 공통 OpenAI-compatible 공급자를 사용해요.",
            "API Key configured": "API Key가 설정됨",
            "Convert speech to text.": "음성을 텍스트로 변환해요.",
            "Cloud transcription requires an API key. Add one in Cloud Provider or use the transcription override in Details.": "클라우드 전사를 사용하려면 API Key가 필요해요. 클라우드 공급자에서 추가하거나 세부 설정의 전사 전용 설정을 사용하세요.",
            "Details": "세부 설정",
            "Model": "모델",
            "Custom Standard API Model": "사용자 지정 표준 API 모델",
            "e.g. custom-transcription-model": "예: custom-transcription-model",
            "Add a custom model ID when it is not listed in the main Model menu.": "기본 모델 메뉴에 없는 사용자 지정 모델 ID를 추가해요.",
            "Custom API Model": "사용자 지정 API 모델",
            "e.g. provider/custom-model": "예: provider/custom-model",
            "Use Model": "모델 사용",
            "Enter an API model ID that is not listed above. Use the main Model menu to return to a listed model.": "위 목록에 없는 API 모델 ID를 입력해요. 목록의 모델로 돌아가려면 위의 모델 메뉴에서 선택하세요.",
            "Show Realtime transcription option": "실시간 전사 옵션 표시",
            "Download required": "다운로드 필요",
            "Used as the model above": "위 모델로 사용 중",
            "Install the native Local Whisper model to use this option": "이 옵션을 사용하려면 Local Whisper 모델을 설치하세요",
            "Downloading...": "다운로드 중...",
            "Local Whisper Download in Progress": "Local Whisper 다운로드 진행 중",
            "Closing Settings will cancel the model download and remove the partial file.": "Settings를 닫으면 모델 다운로드가 취소되고 완료되지 않은 파일이 제거돼요.",
            "Keep Settings Open": "Settings 열어 두기",
            "Close and Cancel Download": "닫고 다운로드 취소",
            "Post-processing": "후처리",
            "Clean up wording, formatting, and language.": "문장 표현, 형식, 언어를 정리해요.",
            "Add an API key in Cloud Provider to enable Post-processing.": "후처리를 활성화하려면 클라우드 공급자에서 API Key를 추가하세요.",
            "Post-processing is on, but cloud processing is unavailable until an API key is configured.": "후처리가 켜져 있지만 API Key를 설정하기 전에는 클라우드 처리를 사용할 수 없어요.",
            "Normal dictation uses the raw transcript while Post-processing is off. Edit Mode still uses this model configuration.": "후처리가 꺼져 있으면 일반 받아쓰기는 원본 전사문을 사용해요. Edit Mode는 계속 이 모델 설정을 사용해요.",
            "Context": "컨텍스트",
            "Use the current app and screen to improve context.": "현재 앱과 화면을 사용해 맥락을 보완해요.",
            "Add an API key in Cloud Provider to enable Context.": "컨텍스트를 활성화하려면 클라우드 공급자에서 API Key를 추가하세요.",
            "Context is on, but AI context analysis is unavailable until an API key is configured.": "컨텍스트가 켜져 있지만 API Key를 설정하기 전에는 AI 컨텍스트 분석을 사용할 수 없어요.",
            "Context capture is off. Quill skips app context and screenshots for normal dictation.": "컨텍스트 캡처가 꺼져 있어요. Quill은 일반 받아쓰기에서 앱 맥락과 스크린샷을 건너뛰어요.",
            "This model does not support screen Context.": "이 모델은 화면 컨텍스트를 지원하지 않아요.",
            "Choose an image-capable model to enable Context.": "Context를 활성화하려면 이미지를 지원하는 모델을 선택하세요.",
            "Paste Automatically": "자동으로 붙여넣기",
            "When off, Quill copies the transcript to the clipboard so you can paste it manually.": "끄면 Quill이 전사문을 클립보드에 복사하며, 필요할 때 직접 붙여넣을 수 있어요.",
            "Used for transcript cleanup and Edit Mode transforms.": "전사문 정리와 Edit Mode 변환에 사용해요.",
            "Used for context inference, with a text-only retry when screenshot analysis fails.": "컨텍스트 추론에 사용하며, 스크린샷 분석에 실패하면 텍스트 전용으로 다시 시도해요.",
            "Cloud": "클라우드",
            "On This Mac": "이 Mac에서",
            "Recommended": "권장",
            "This model will become active when the download finishes.": "다운로드가 완료되면 이 모델로 바뀌어요.",
            "This removes the downloaded Local AI model. You can download it again later.": "다운로드한 로컬 AI 모델을 삭제해요. 나중에 다시 다운로드할 수 있어요.",
            "Cancel Local AI model download": "로컬 AI 모델 다운로드 취소",
            "Choosing a cloud model sends your text, including Edit Mode selections and screen context, to it when the on-device model fails.": "클라우드 모델을 고르면 온디바이스 모델이 실패할 때 Edit Mode에서 선택한 글과 화면 문맥을 포함한 텍스트가 그 모델로 전송돼요.",
            "Choosing a cloud model sends the meeting transcript to it when the on-device model fails.": "클라우드 모델을 고르면 온디바이스 모델이 실패할 때 회의 전사문이 그 모델로 전송돼요.",
            "Local Context reads app and window text and analyzes screenshots on this Mac. Screenshots never leave this Mac.": "로컬 Context는 앱과 창의 텍스트를 읽고 스크린샷을 이 Mac에서 분석해요. 스크린샷은 이 Mac을 벗어나지 않아요.",
            "The best text quality, but uses more memory.": "글 정리 품질이 가장 좋지만 메모리를 더 많이 써요.",
            "The previously selected on-device model is no longer available. Explicitly select Qwen3.5 4B to continue locally.": "이전에 선택한 온디바이스 모델을 더 이상 사용할 수 없어요. 로컬에서 계속하려면 Qwen3.5 4B를 직접 선택하세요.",
            "The previously selected on-device model is no longer available. Context requires an image-capable model.": "이전에 선택한 온디바이스 모델을 더 이상 사용할 수 없어요. Context에는 이미지 지원 모델이 필요해요.",
            "Previously selected on-device model": "이전에 선택한 온디바이스 모델",
            "This on-device model is no longer available and cannot be used.": "이 온디바이스 모델은 더 이상 제공되지 않으며 사용할 수 없어요.",
            "Canceled": "취소됨",
            "Selected": "선택됨",
            "Not selected": "선택되지 않음",
            "Post-Processing Fallback Model": "후처리 대체 모델",
            "Fallback Model": "대체 모델",
            "Summary Fallback Model": "요약 대체 모델",
            "Tried once for transcript cleanup and Edit Mode when the model above fails or is rate-limited. A local fallback is also tried when the model above can't be reached.": "위 모델이 실패하거나 요청 한도에 걸리면 전사문 정리와 Edit Mode에서 한 번 대신 사용해요. 로컬 대체 모델은 위 모델에 연결되지 않을 때도 사용해요.",
            "Tried once when the summary model above fails or is rate-limited. A local fallback is also tried when the summary model above can't be reached.": "위 요약 모델이 실패하거나 요청 한도에 걸리면 한 번 대신 사용해요. 로컬 대체 모델은 위 요약 모델에 연결되지 않을 때도 사용해요.",
            "Edit Mode uses this model, fallback model, Output Language, and Custom Vocabulary. Invocation Style and Extra Modifier remain in Shortcuts.": "Edit Mode는 이 모델, 대체 모델, 출력 언어 및 사용자 지정 어휘를 사용해요. 실행 방식과 추가 보조 키는 단축키에 그대로 있어요.",
            "Output Language remains available for Edit Mode transforms.": "출력 언어는 Edit Mode 변환에서도 계속 사용할 수 있어요.",
            "Output Language is unavailable while Post-processing and Edit Mode are off.": "후처리와 Edit Mode가 모두 꺼져 있으면 출력 언어를 사용할 수 없어요.",
            "Final transcript language for post-processing and Edit Mode transforms.": "후처리와 Edit Mode 변환에 사용할 최종 전사문 언어예요.",
            "Spoken language hint for speech recognition. Auto Detect works for most users.": "음성 인식을 위한 발화 언어 힌트예요. 대부분의 사용자는 자동 감지를 사용하면 돼요.",
            "Stream audio while recording (realtime)": "녹음 중 오디오 스트리밍(실시간)",
            "Streams audio through the provider's OpenAI-compatible /v1/realtime WebSocket so transcription runs while you speak.": "제공자의 OpenAI-compatible /v1/realtime WebSocket으로 오디오를 스트리밍하여 말하는 동안 전사를 실행해요.",
            "Realtime Transcription Model": "실시간 전사 모델",
            "Used only for realtime streaming. Leave empty for providers that supply a server default.": "실시간 스트리밍에만 사용해요. 서버 기본값을 제공하는 공급자에서는 비워 두세요."
        ]

        for (key, korean) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key)
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == korean)
        }
        // The fallback picker's None option (#580).
        assert(localizedCatalogString("No Fallback Model", language: "en", bundle: bundle) == "None")
        assert(localizedCatalogString("No Fallback Model", language: "ko", bundle: bundle) == "사용 안 함")
    }

    private static func testMeetingSummaryCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Meeting Summary": "회의 요약",
            "Create a reviewable summary from completed transcripts.":
                "완료된 전사문으로 검토할 수 있는 회의 요약을 만들어요.",
            "Meeting Summary is off. Existing summaries are kept.":
                "회의 요약이 꺼져 있어요. 기존 요약은 그대로 남아요.",
            "Meeting Summary is on, but cloud summarization is unavailable until an API key is configured.":
                "회의 요약이 켜져 있지만 API Key를 설정하기 전에는 클라우드 요약을 사용할 수 없어요.",
            "Transcript": "전사문",
            "Summary": "요약",
            "Create Summary": "요약 만들기",
            "Regenerate Summary": "요약 다시 만들기",
            "Quick review draft": "빠른 검토 초안",
            "Generated from this transcript and calendar details. Review before sharing.":
                "이 전사문과 캘린더 세부 정보로 생성했어요. 공유하기 전에 검토하세요.",
            "Transcript changed after this summary was generated.":
                "이 요약을 만든 뒤 전사문이 바뀌었어요.",
            "Meeting Summary is off": "회의 요약이 꺼져 있어요",
            "This saved summary is still available. Turn the feature on to regenerate it.":
                "저장된 요약은 계속 볼 수 있어요. 다시 만들려면 기능을 켜세요.",
            "Summary model is unavailable.": "요약 모델을 사용할 수 없어요.",
            "No summary text to copy.": "복사할 요약 텍스트가 없어요.",
            "Open Model Settings": "모델 설정 열기",
            "Overview": "개요",
            "Key Points": "핵심 내용",
            "Decisions": "결정 사항",
            "Action Items": "할 일",
            "Open Questions": "미해결 질문",
            "View in Transcript": "전사문에서 보기",
            "Owner needs review": "담당자 확인 필요",
            "Due date needs review": "기한 확인 필요",
            "What do you want to delete?": "무엇을 삭제할까요?",
            "Delete Summary Only": "요약만 삭제",
            "Delete Entire Note": "노트 전체 삭제",
            "Deleting the entire note removes its recording, transcript, and summary. Neither can be undone.":
                "노트 전체를 지우면 녹음, 전사문, 요약이 모두 지워져요. 어느 쪽이든 되돌릴 수 없어요.",
            "Deleting the entire note moves its recording, transcript, and summary to Recently Deleted. Deleting only the summary can't be undone.":
                "노트 전체를 지우면 녹음, 전사문, 요약이 모두 최근 삭제로 가요. 요약만 지우면 되돌릴 수 없어요.",
            "Note deleted": "노트를 삭제했어요",
            "%lld notes deleted": "노트 %lld개를 삭제했어요",
            "You can restore it from Recently Deleted for 30 days.": "30일 동안 최근 삭제에서 복구할 수 있어요.",
            "Show Less": "접기",
            "Could not delete summary.": "요약을 삭제하지 못했어요.",
            "Meeting Summary is off. Turn it on in Model Settings to create a summary.":
                "회의 요약이 꺼져 있어요. 모델 설정에서 켜면 요약을 만들 수 있어요.",
            "Summary service unavailable": "요약 서비스를 사용할 수 없음",
            "The selected provider could not create a meeting summary right now.":
                "선택한 제공자가 지금은 회의 요약을 만들지 못했어요.",
            "Try Regenerate again later, or choose another configured model in Meeting Summary settings.":
                "잠시 후 다시 만들기를 시도하거나, 회의 요약 설정에서 다른 모델을 선택하세요.",
            "Summary response could not be read": "요약 응답을 읽을 수 없음",
            "Response cut off": "응답 잘림",
            "Retry Summary": "요약 재시도",
            "Some evidence could not be verified.": "일부 근거를 확인하지 못했어요.",
            "Review the summary before sharing it.": "공유하기 전에 요약을 검토하세요.",
            "Summary language could not be determined": "요약 언어를 확인할 수 없어요",
            "The provider returned a response Quill could not use for the summary.":
                "제공자가 Quill에서 요약에 사용할 수 없는 응답을 보냈어요.",
            "Try Regenerate again. If it continues, check the provider configuration.":
                "다시 만들기를 시도하세요. 계속되면 제공자 설정을 확인하세요.",
            "The on-device model couldn't make a usable summary.":
                "기기 안의 모델이 쓸 수 있는 요약을 만들지 못했어요.",
            "Try Regenerate again. If it continues, choose another model in Meeting Summary settings.":
                "다시 만들기를 시도하세요. 계속되면 회의 요약 설정에서 다른 모델을 선택하세요."
        ]

        for (key, korean) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key)
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == korean)
        }
    }

    private static func testModelDownloadTerminationCopyLocalizes() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Quit while models are downloading?": "모델 다운로드가 진행 중이에요. Quill을 종료할까요?",
            "Quill will cancel unfinished model downloads and delete partial files before quitting.":
                "종료하면 완료되지 않은 모델 다운로드가 취소되고 부분 다운로드 파일이 삭제돼요.",
            "Quit and Cancel Downloads": "종료하고 다운로드 취소"
        ]

        for (key, korean) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key)
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == korean)
        }
    }

    private static func testCombinedAudioSourceUnavailableReasonsLocalize() throws {
        let bundle = try compiledLocalizationBundle()
        let expected: [String: String] = [
            "Realtime is unavailable with Microphone + System Audio":
                "실시간은 마이크 + 시스템 오디오에서 사용할 수 없어요",
            "Apple Live is unavailable with Microphone + System Audio":
                "Apple 라이브는 마이크 + 시스템 오디오에서 사용할 수 없어요",
            "Microphone + System Audio": "마이크 + 시스템 오디오",
            "%@ + System Audio": "%@ + 시스템 오디오",
            "Used for Microphone and Microphone + System Audio.":
                "마이크 및 마이크 + 시스템 오디오에 사용돼요."
        ]

        for (key, korean) in expected {
            assert(localizedCatalogString(key, language: "en", bundle: bundle) == key)
            assert(localizedCatalogString(key, language: "ko", bundle: bundle) == korean)
        }
    }

    private static func compiledLocalizationBundle() throws -> Bundle {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let localizationRoot = ProcessInfo.processInfo.environment["QUILL_LOCALIZATION_DIR"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent("build/localization")
        guard let bundle = Bundle(path: localizationRoot.path) else {
            throw NSError(domain: "SettingsLocalizationTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing compiled localization bundle"])
        }
        return bundle
    }
}
