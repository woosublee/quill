import Foundation
import QuillNoteCore

@main
struct NoteTitleResolutionTests {
    static func main() {
        testItemCustomTitleWins()
        testAppliedCalendarTitleWinsOverTranscriptTitle()
        testSuggestedCalendarTitleDoesNotOverrideTranscriptTitle()
        testFallbackUsedWhenNoContentOrAppliedCalendarTitle()
        testTranscribingFallbackWinsOverFailedEmptyContent()
        testAppliedCalendarTitleKeepsWinningWhileTranscribing()
        testPostProcessingTitleWhileTranscribing()
        testProcessingTitlesAreLocalized()
        testCalendarAppliedTitleIncludesRecordingDate()
        testRecoveredRecordingTitlesNameAvailableSource()
        testStorageInterruptionReasonWinsRecoveredTitle()
        testEveryInterruptedPlaceholderFormTitlesAsTranscribing()
        testAudioOnlyTitleUsesNormalPrecedence()
        testSuggestedCalendarTitleShownEvenWhenTranscriptReadsLikeIt()
        testSuggestedCalendarTitleTreatsWhitespaceTitleAsNone()
        testDateTitleUsesRecordingStartAndLocale()
        testToolTitleKeepsTheTranscriptsFirstLine()
        testSuggestedCalendarTitleShownWhenItWouldChangeTheTitle()
        testOutsideTitleChangeReplacesTheDraft()
        testOutsideTitleChangeKeepsAnUnsavedEdit()
        testOutsideTitleChangeReplacesATrailingSpaceDraft()
        testOutsideTitleChangeMatchingTheDraftChangesNothing()
        testTypedTitleIsSavedTrimmedAndNilWhenEmpty()
        testMultilineTitlesReadAndSaveAsOneLine()
        print("NoteTitleResolutionTests passed")
    }

    private static func testItemCustomTitleWins() {
        let item = item(
            transcript: "Transcript title",
            calendarMatch: match(title: "Calendar title", titleState: .applied),
            customTitle: "Manual title"
        )
        let title = NoteTitleResolver.displayTitle(for: item)
        assert(title == "Manual title")
    }

    private static func testAppliedCalendarTitleWinsOverTranscriptTitle() {
        let item = item(transcript: "Transcript title", calendarMatch: match(title: "Calendar title", titleState: .applied))
        let title = NoteTitleResolver.displayTitle(for: item)
        assert(title == "Calendar title")
    }

    private static func testSuggestedCalendarTitleDoesNotOverrideTranscriptTitle() {
        let item = item(transcript: "Transcript title", calendarMatch: match(title: "Calendar title", titleState: .suggested))
        let title = NoteTitleResolver.displayTitle(for: item)
        // An untitled note is named by when it was recorded, as its detail
        // placeholder and the iPhone app show it.
        assert(title == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))
    }

    private static func testFallbackUsedWhenNoContentOrAppliedCalendarTitle() {
        let item = item(transcript: "", calendarMatch: nil)
        let title = NoteTitleResolver.displayTitle(for: item)
        assert(title == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))
    }

    private static func testTranscribingFallbackWinsOverFailedEmptyContent() {
        let item = item(transcript: "", calendarMatch: nil, postProcessingStatus: "Error: Previous failure")
        let title = NoteTitleResolver.displayTitle(for: item, isTranscribing: true)
        assert(title == "Transcribing...")
    }

    private static func testPostProcessingTitleWhileTranscribing() {
        let item = item(transcript: "", calendarMatch: nil)
        let title = NoteTitleResolver.displayTitle(
            for: item,
            isTranscribing: true,
            isPostProcessing: true
        )
        assert(title == "Post-processing...")
        // Post-processing only labels a note that is still being processed.
        assert(NoteTitleResolver.displayTitle(for: item, isPostProcessing: true) == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))
    }

    private static func testProcessingTitlesAreLocalized() {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("quill-note-title-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let localizationDirectory = root.appendingPathComponent("ko.lproj", isDirectory: true)
        try! FileManager.default.createDirectory(at: localizationDirectory, withIntermediateDirectories: true)
        try! """
        "Transcribing..." = "전사 중...";
        "Post-processing..." = "후처리 중...";
        "Recording..." = "녹음 중...";
        """.write(
            to: localizationDirectory.appendingPathComponent("Localizable.strings"),
            atomically: true,
            encoding: .utf8
        )
        let bundle = Bundle(path: root.path)!
        let empty = item(transcript: "", calendarMatch: nil)

        assert(NoteTitleResolver.displayTitle(for: empty, isTranscribing: true, language: "ko", bundle: bundle) == "전사 중...")
        assert(NoteTitleResolver.displayTitle(for: empty, isTranscribing: true, isPostProcessing: true, language: "ko", bundle: bundle) == "후처리 중...")
        let placeholder = item(
            transcript: "",
            calendarMatch: nil,
            postProcessingStatus: PipelineHistoryItem.transcriptionRecoveryPlaceholderStatus
        )
        assert(NoteTitleResolver.displayTitle(for: placeholder, language: "ko", bundle: bundle) == "전사 중...")
        let live = item(transcript: "", calendarMatch: nil, postProcessingStatus: "live-recording")
        assert(NoteTitleResolver.displayTitle(for: live, language: "ko", bundle: bundle) == "녹음 중...")
    }

    private static func testAppliedCalendarTitleKeepsWinningWhileTranscribing() {
        let item = item(transcript: "", calendarMatch: match(title: "Calendar title", titleState: .applied), postProcessingStatus: "Error: Previous failure")
        let title = NoteTitleResolver.displayTitle(for: item, isTranscribing: true)
        assert(title == "Calendar title")
    }

    private static func testCalendarAppliedTitleIncludesRecordingDate() {
        let recordingStartedAt = Date(timeIntervalSince1970: 1_746_422_400)
        let title = NoteTitleResolver.calendarAppliedTitle(
            suggestedTitle: "Team Standup",
            recordingStartedAt: recordingStartedAt
        )
        assert(title == "2025-05-05 Team Standup")
    }

    private static func testRecoveredRecordingTitlesNameAvailableSource() {
        let cases: [(RecoveredRecordingMode, String)] = [
            (.complete, "Recording interrupted"),
            (.microphoneOnly, "Microphone audio recovered"),
            (.systemAudioOnly, "System Audio recovered"),
            (.partial, "Some audio recovered")
        ]
        for (mode, expected) in cases {
            let recovered = item(
                transcript: "",
                calendarMatch: nil,
                postProcessingStatus: mode.recoveredStatus
            )
            assert(NoteTitleResolver.displayTitle(for: recovered) == expected)
        }
    }

    private static func testStorageInterruptionReasonWinsRecoveredTitle() {
        let cases: [(RecordingInterruptionReason, String)] = [
            (.storageFull, "Recording stopped: storage full"),
            (.permissionDenied, "Recording stopped: storage unavailable"),
            (.journalIOFailure, "Recording stopped: save error")
        ]
        for (reason, expected) in cases {
            let context = RecoveredRecordingContext(
                mode: .partial,
                interruptionReason: reason
            )
            let recovered = item(
                transcript: "",
                calendarMatch: nil,
                postProcessingStatus: context.recoveredStatus
            )
            assert(NoteTitleResolver.displayTitle(for: recovered) == expected)
        }
    }

    private static func testEveryInterruptedPlaceholderFormTitlesAsTranscribing() {
        let statuses = [
            "transcription-interrupted",
            "transcription-interrupted:storage-full",
            "transcription-interrupted:partial",
            "transcription-interrupted:microphone-only",
            "transcription-interrupted:permission-denied:system-audio-only",
            "transcription-interrupted:journal-io-failure:partial",
            "importing"
        ]
        for status in statuses {
            let interrupted = item(
                transcript: "",
                calendarMatch: nil,
                postProcessingStatus: status
            )
            assert(
                NoteTitleResolver.displayTitle(for: interrupted) == "Transcribing...",
                "\(status) titles as transcribing"
            )
            assert(!NoteTitleResolver.isNamedByDate(interrupted))
        }
        // A status that only looks interrupted is a settled note, named by date.
        let malformed = item(
            transcript: "",
            calendarMatch: nil,
            postProcessingStatus: "transcription-interrupted:unknown-reason"
        )
        assert(NoteTitleResolver.displayTitle(for: malformed) == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))
    }

    private static func testAudioOnlyTitleUsesNormalPrecedence() {
        let audioOnly = PipelineHistoryItem.audioOnly(
            timestamp: Date(timeIntervalSince1970: 10),
            recordingStartedAt: Date(timeIntervalSince1970: 1),
            recordingEndedAt: Date(timeIntervalSince1970: 10),
            calendarMatch: nil,
            audioFileName: "recording.wav",
            transcriptionLanguageCode: "auto",
            localTranscriptionModelID: "remembered-model"
        )
        // Its row preview says "Not transcribed"; the name is when its
        // recording started, as the row's date reads it.
        assert(NoteTitleResolver.displayTitle(for: audioOnly) == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))

        let calendarMatch = CalendarEventMatch(
            calendarID: "calendar",
            eventID: "event",
            title: "Weekly Sync",
            start: Date(timeIntervalSince1970: 1),
            end: Date(timeIntervalSince1970: 10),
            matchSource: .overlapSuggestion,
            titleState: .applied
        )
        let calendar = PipelineHistoryItem.audioOnly(
            timestamp: Date(timeIntervalSince1970: 10),
            recordingStartedAt: Date(timeIntervalSince1970: 1),
            recordingEndedAt: Date(timeIntervalSince1970: 10),
            calendarMatch: calendarMatch,
            audioFileName: "recording.wav",
            transcriptionLanguageCode: "auto",
            localTranscriptionModelID: "remembered-model"
        )
        assert(NoteTitleResolver.displayTitle(for: calendar) == "Weekly Sync")
        assert(
            NoteTitleResolver.displayTitle(
                for: audioOnly.withCustomTitle("My recording")
            ) == "My recording"
        )
    }

    // An untitled note is named by its date, so a transcript that happens
    // to read like the applied title doesn't count as that title: the
    // suggestion is offered.
    private static func testSuggestedCalendarTitleShownEvenWhenTranscriptReadsLikeIt() {
        let appliedTitle = NoteTitleResolver.calendarAppliedTitle(
            suggestedTitle: "Team Standup",
            recordingStartedAt: Date(timeIntervalSince1970: 1)
        )
        let note = item(
            transcript: appliedTitle,
            calendarMatch: match(title: "Team Standup", titleState: .suggested)
        )
        assert(NoteTitleResolver.suggestedCalendarTitle(for: note)?.applied == appliedTitle)
    }

    // A whitespace-only title counts as none, as everywhere else. A note's
    // own title no longer hides the suggestion (#832); closing it does.
    private static func testSuggestedCalendarTitleTreatsWhitespaceTitleAsNone() {
        let blank = item(
            transcript: "Synthetic transcript",
            calendarMatch: match(title: "Team Standup", titleState: .suggested),
            customTitle: "   "
        )
        assert(NoteTitleResolver.suggestedCalendarTitle(for: blank)?.suggested == "Team Standup")
        let titled = item(
            transcript: "Synthetic transcript",
            calendarMatch: match(title: "Team Standup", titleState: .suggested),
            customTitle: "  Planning  "
        )
        assert(NoteTitleResolver.suggestedCalendarTitle(for: titled)?.suggested == "Team Standup")
        assert(NoteTitleResolver.suggestedCalendarTitle(for: titled, isDismissed: true) == nil)
    }

    private static func testDateTitleUsesRecordingStartAndLocale() {
        var note = item(transcript: "Synthetic transcript", calendarMatch: nil)
        let saved = NoteTitleResolver.displayTitle(for: note)
        assert(saved == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 1)))
        note = PipelineHistoryItem(
            timestamp: Date(timeIntervalSince1970: 7_200),
            recordingStartedAt: Date(timeIntervalSince1970: 3_600),
            rawTranscript: "Synthetic transcript",
            postProcessedTranscript: "Synthetic transcript",
            postProcessingPrompt: nil,
            contextSummary: "",
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "No screenshot",
            postProcessingStatus: "Post-processing succeeded",
            debugStatus: "Done",
            customVocabulary: ""
        )
        assert(NoteTitleResolver.displayTitle(for: note) == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 3_600)), "the recording's start, as the row's date")
        let korean = NoteTitleResolver.displayTitle(for: note, locale: Locale(identifier: "ko_KR"))
        assert(korean == NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 3_600), locale: Locale(identifier: "ko_KR")))
        assert(korean != NoteTitleResolver.dateTitle(for: Date(timeIntervalSince1970: 3_600), locale: Locale(identifier: "en_US")), "the row's locale decides")
        assert(NoteTitleResolver.isNamedByDate(note))
        let live = item(transcript: "", calendarMatch: nil, postProcessingStatus: "live-recording")
        assert(!NoteTitleResolver.isNamedByDate(live), "a note being recorded keeps its state name")
    }

    /// AI tools (MCP) keep telling notes apart by their content.
    private static func testToolTitleKeepsTheTranscriptsFirstLine() {
        let note = item(transcript: "\n  Weekly sync  \nNotes follow", calendarMatch: nil)
        assert(NoteTitleResolver.toolTitle(for: note) == "Weekly sync")
        let titled = item(transcript: "Weekly sync", calendarMatch: nil, customTitle: "Planning")
        assert(NoteTitleResolver.toolTitle(for: titled) == "Planning")
        // Without a transcript, tools keep the names they always got.
        let empty = item(transcript: "", calendarMatch: nil)
        assert(NoteTitleResolver.toolTitle(for: empty) == "(No content)")
        let failed = item(transcript: "", calendarMatch: nil, postProcessingStatus: "Error: Previous failure")
        assert(NoteTitleResolver.toolTitle(for: failed) == "New Recording")
        let audioOnly = PipelineHistoryItem.audioOnly(
            timestamp: Date(timeIntervalSince1970: 10),
            recordingStartedAt: Date(timeIntervalSince1970: 1),
            recordingEndedAt: Date(timeIntervalSince1970: 10),
            calendarMatch: nil,
            audioFileName: "recording.wav",
            transcriptionLanguageCode: "auto",
            localTranscriptionModelID: "remembered-model"
        )
        assert(NoteTitleResolver.toolTitle(for: audioOnly) == "Audio recording")
    }

    private static func testSuggestedCalendarTitleShownWhenItWouldChangeTheTitle() {
        let note = item(
            transcript: "Unrelated transcript content",
            calendarMatch: match(title: "Team Standup", titleState: .suggested)
        )
        assert(NoteTitleResolver.suggestedCalendarTitle(for: note)?.suggested == "Team Standup")
    }

    // The title field's rules, shared with the iPhone (`NoteTitleEditorState`, #697).
    private static func testOutsideTitleChangeReplacesTheDraft() {
        var editor = NoteTitleEditorState(noteID: 1, title: "Old title")
        editor.synchronize(noteID: 1, title: "Title from another Mac")
        assert(editor.draft == "Title from another Mac")
        // A title cleared on another Mac clears the field.
        editor.synchronize(noteID: 1, title: nil)
        assert(editor.draft == "")
    }

    private static func testOutsideTitleChangeKeepsAnUnsavedEdit() {
        var editor = NoteTitleEditorState(noteID: 1, title: "Old title")
        editor.draft = "Typing here"
        editor.synchronize(noteID: 1, title: "Title from another Mac")
        assert(editor.draft == "Typing here")
        assert(editor.commit(tidiesDraft: false)?.title == "Typing here")

        // Editing back to the old title after a rename elsewhere still saves it.
        var renamed = NoteTitleEditorState(noteID: 1, title: "A")
        renamed.draft = "AB"
        renamed.synchronize(noteID: 1, title: "C")
        assert(renamed.draft == "AB")
        renamed.draft = "A"
        assert(renamed.commit(tidiesDraft: false)?.title == "A")
    }

    // Only a trailing space over the saved title isn't an edit: a rename from
    // another Mac replaces it instead of being saved over.
    private static func testOutsideTitleChangeReplacesATrailingSpaceDraft() {
        var editor = NoteTitleEditorState(noteID: 1, title: "A")
        editor.draft = "A "
        editor.synchronize(noteID: 1, title: "C")
        assert(editor.draft == "C")
        assert(editor.commit(tidiesDraft: false) == nil)
    }

    private static func testOutsideTitleChangeMatchingTheDraftChangesNothing() {
        // This Mac's own save comes back as the same title, and the save
        // trims, so a space typed between words survives it.
        var editor = NoteTitleEditorState(noteID: 1, title: "Old")
        editor.draft = "Team "
        let commit = editor.commit(tidiesDraft: false)
        assert(commit?.title == "Team")
        assert(editor.draft == "Team ")
        if let commit { editor.complete(commit) }
        editor.synchronize(noteID: 1, title: "Team")
        assert(editor.draft == "Team ")
        assert(editor.persistedTitle == "Team")
        assert(editor.commit(tidiesDraft: false) == nil)

        // Clearing the field saves no title.
        editor.draft = "   "
        assert(editor.commit(tidiesDraft: false)?.title == nil)
    }

    private static func testTypedTitleIsSavedTrimmedAndNilWhenEmpty() {
        assert(NoteTitleResolver.normalizedCustomTitle("  Team sync \n") == "Team sync")
        assert(NoteTitleResolver.normalizedCustomTitle("   ") == nil)
        assert(NoteTitleResolver.normalizedCustomTitle("") == nil)
    }

    // Catches #361: a title saved with line breaks (an older multi-line
    // field, another device, or a calendar event) showing, saving, or being
    // suggested with them on the Mac while the iPhone reads it as one line.
    private static func testMultilineTitlesReadAndSaveAsOneLine() {
        let typed = item(transcript: "Synthetic", calendarMatch: nil, customTitle: " First\n\n Second \n")
        precondition(NoteTitleResolver.displayTitle(for: typed) == "First Second")
        precondition(NoteTitleResolver.displayTitleSource(for: typed) == .custom)
        precondition(NoteTitleEditorState(noteID: 1, title: typed.customTitle).draft == "First Second")
        precondition(NoteTitleEditorState(noteID: 1, title: nil).draft == "")
        precondition(NoteTitleResolver.normalizedCustomTitle("A\r\nB\u{2028}C") == "A B C")
        precondition(NoteTitleResolver.normalizedCustomTitle(" \n ") == nil)

        let applied = item(
            transcript: "Synthetic",
            calendarMatch: match(title: "Weekly\nsync", titleState: .applied)
        )
        precondition(NoteTitleResolver.displayTitle(for: applied) == "Weekly sync")

        let suggested = item(
            transcript: "Synthetic",
            calendarMatch: match(title: "Weekly\nsync", titleState: .suggested)
        )
        let suggestion = NoteTitleResolver.suggestedCalendarTitle(for: suggested)
        precondition(suggestion?.suggested == "Weekly sync")
        precondition(suggestion?.applied.hasSuffix(" Weekly sync") == true)
        precondition(suggestion?.applied.contains("\n") == false)

        // A stored "A\nB" shows as "A B", and isn't written back unless edited.
        var editor = NoteTitleEditorState(noteID: 1, title: "Old")
        editor.synchronize(noteID: 1, title: "A\nB")
        precondition(editor.draft == "A B")
        precondition(editor.commit(tidiesDraft: false) == nil)
    }

    private static func item(
        transcript: String,
        calendarMatch: CalendarEventMatch?,
        postProcessingStatus: String = "Post-processing succeeded",
        customTitle: String? = nil
    ) -> PipelineHistoryItem {
        PipelineHistoryItem(
            timestamp: Date(timeIntervalSince1970: 1),
            calendarMatch: calendarMatch,
            rawTranscript: transcript,
            postProcessedTranscript: transcript,
            postProcessingPrompt: nil,
            contextSummary: "",
            contextPrompt: nil,
            contextScreenshotDataURL: nil,
            contextScreenshotStatus: "No screenshot",
            postProcessingStatus: postProcessingStatus,
            debugStatus: "Done",
            customVocabulary: "",
            customTitle: customTitle
        )
    }

    private static func match(title: String, titleState: CalendarTitleState) -> CalendarEventMatch {
        CalendarEventMatch(calendarID: "calendar", eventID: "event", title: title, start: Date(timeIntervalSince1970: 1), end: Date(timeIntervalSince1970: 2), matchSource: .overlapSuggestion, titleState: titleState)
    }
}
