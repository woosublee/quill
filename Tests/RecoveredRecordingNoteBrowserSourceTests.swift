import Foundation

@main
struct RecoveredRecordingNoteBrowserSourceTests {
    static func main() throws {
        let source = try String(
            contentsOfFile: "Sources/NoteBrowserView.swift",
            encoding: .utf8
        )
        let appStateSource = try String(
            contentsOfFile: "Sources/AppState.swift",
            encoding: .utf8
        )

        try testDesignCleanup628(source)
        precondition(source.contains("private var isRecoveredRecording: Bool"))
        precondition(source.contains("private var recoveredRecordingContext: RecoveredRecordingContext"))
        precondition(source.contains("item.recoveredRecordingContext"))
        precondition(source.contains("private var recoveryTitle: String"))
        precondition(source.contains("private var recoveryPresentation: QuillUserIssuePresentation"))
        precondition(source.contains("localizedCatalogString(recoveredRecordingContext.titleLocalizationKey)"))
        precondition(source.contains("body: recoveredRecordingContext.localizedResult()"))
        precondition(source.contains("suggestion: recoveredRecordingContext.localizedCause() ?? \"\""))
        // A recovered recording uses the same centered empty state as a
        // failed note, with the recovery icon and a Transcribe action.
        precondition(source.contains("presentation: recoveryPresentation"))
        precondition(source.contains("actionTitleOverride: \"Transcribe\""))
        precondition(source.contains("systemImageOverride: \"arrow.clockwise\""))
        // A failed note has no header indicator; its empty state explains.
        precondition(!source.contains(".help(\"Transcription failed\")"))
        // Downloading only downloads; the player waits for the user to press play.
        precondition(!source.contains("playsOnAppear"))
        precondition(source.contains("NoteAudioBar(item: item, downloader: appState.noteAudioDownloader, onMessage: { showToast($0) }, position: playback)"))
        precondition(source.contains("appState.retryTranscription(item: item, choice: nil, comparesFirst: true)"))
        precondition(source.contains("case .needsModelSelection, .needsProviderConfiguration:"))
        precondition(source.contains("appState.openProviderSettings()"))
        precondition(appStateSource.contains("func openProviderSettings()"))
        precondition(appStateSource.contains("selectedSettingsTab = .models"))
        precondition(appStateSource.contains("NotificationCenter.default.post(name: .showSettings, object: nil)"))
        precondition(source.contains("appState.moveHistoryEntryToRecentlyDeleted(id: id)"))
        // The recovered mark is drawn by the shared meta line at full strength (#736 step 9).
        let recoveredMetaLine = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteDetailMetaLine.swift", encoding: .utf8)) ?? ""
        precondition(recoveredMetaLine.contains("Image(systemName: \"arrow.clockwise.circle\")"))
        precondition(recoveredMetaLine.contains(".foregroundStyle(QuillColor.statusProcessing)"))
        precondition(source.contains("showsRecoveredIndicator: isRecoveredRecording,"))
        precondition(source.contains("if isRecoveredRecording {"))
        precondition(source.contains("} else if isError {"))
        precondition(source.contains("appState.cloudTranscriptionProgressByHistoryID[item.id]"))
        precondition(source.contains("cloudProgress: appState.cloudTranscriptionProgressByHistoryID[item.id]"))
        // Cloud chunk progress, "Transcribing…", and "Post-processing…" share
        // one stage label in the note detail: the shared work status (#697).
        // Since #768 the note's work comes from AppState's board.
        let workStatus = (try? String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)) ?? ""
        precondition(source.contains("NoteWorkStatusView(workStatusPresentation(processingWorkStatus), style: .centered)"))
        precondition(source.contains("noteWorkBoard.work(for: item.id.uuidString)"))
        precondition(workStatus.contains("sendNoteWork(.cloudTranscriptionResuming(shown), noteID: noteID)"))
        precondition(source.contains("appState.postProcessingNoteIDs.contains(item.id)"))
        precondition(source.contains("actionState.showsRetryButton"))
        precondition(source.contains("NoteFileExportView("))
        // The toolbar is the shared QuillNoteUI view; its Mac save symbol.
        let sharedToolbar = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteFloatingToolbar.swift", encoding: .utf8)) ?? ""
        precondition(sharedToolbar.contains("static let saveSymbol = \"square.and.arrow.down\""))
        try testRetryWithoutReadyModelUsesToast(source)
        testEmptyHistoryShowsOneEmptyState(source)
        testNoteBrowserHeaderLayout(source)
        try testAudioOnlyNoteUsesDedicatedNormalState()
        try testInputPickerSwitchesActiveRecordingInput(source)
        try testInputMenuCatcherDisablesAndLocalizesSources(source)
        try testNoteDetailAccessibility(source)
        testNoteListKeyboardAndVoiceOver(source)
        testNoteBrowserRespectsDisplayPreferences(source)
        testMenuPillsAreKeyboardAndVoiceOverAccessible(source)
        try testRecoveryImportPreservesSelectedListPosition(source)

        print("RecoveredRecordingNoteBrowserSourceTests passed")
    }

    private static func testNoteBrowserHeaderLayout(_ source: String) {
        let titleRow = block(
            source,
            from: "private var sidebarTitleRow: some View {",
            to: "private var sidebarHeader: some View {"
        )
        // First row shares the title bar: count, search, import, Select/Done.
        precondition(!titleRow.contains("selectedCountText"))
        precondition(!source.contains("noteCountText"))
        precondition(titleRow.contains("headerIconButton(\"magnifyingglass\""))
        precondition(titleRow.contains(".keyboardShortcut(\"f\", modifiers: .command)"))
        precondition(titleRow.contains("headerIconButton(\"waveform.badge.plus\", help: \"Import Audio File\")"))
        precondition(titleRow.contains("Button { selection.endSelectionMode() } label: {"))
        precondition(titleRow.contains("Button(\"Select\") { beginSelection() }"))
        precondition(titleRow.contains(".disabled(selection.showsSelectionUI)"))
        // Done, or Cancel once a note is selected (#779), from the shared rule.
        precondition(titleRow.contains("localizedCatalogString(selection.exitAction.titleKey)"))
        precondition(titleRow.contains(".accessibilityLabel(Text(verbatim: exitTitle))"))
        precondition(!titleRow.contains("Button(\"Done\")"))
        precondition(titleRow.contains(".background(WindowDragArea())"))
        precondition(!source.contains("Text(verbatim: \"Recordings\")"))

        let header = block(
            source,
            from: "private var sidebarHeader: some View {",
            to: "/// True once the first note has scrolled under the header."
        )
        // Fixed-width source and model controls, Select All (or Deselect All)
        // under Done, and a header that is always translucent so fast scrolls
        // never show through.
        precondition(header.contains("inputPickerMenu\n                    modelButton"))
        precondition(header.contains("if isSearchOpen && !selection.showsSelectionUI {\n                    searchField"))
        precondition(header.contains("} else if selection.showsSelectionUI {\n                    Text(verbatim: selectedCountText)"))
        precondition(header.contains("Button(localizedCatalogString(selectAllAction.titleKey))"))
        precondition(header.contains("Text(verbatim: selectedCountText)"))
        precondition(header.contains(".background(QuillTransparency.background(.ultraThinMaterial, reduceTransparency: reduceTransparency))"))
        precondition(source.contains(".frame(width: 66, height: 26)"))
        precondition(source.contains("if appState.selectedAudioSource == .microphoneAndSystemAudio {"))
        precondition(source.contains(".ignoresSafeArea(.container, edges: .top)"))

        let search = block(
            source,
            from: "private var searchField: some View {",
            to: "private func selectionMark(for id: UUID, isSelectable: (UUID) -> Bool)"
        )
        precondition(search.contains(".onExitCommand { closeSearch() }"))
        precondition(search.contains("if !isFocused && searchText.isEmpty"))

        let panel = block(
            source,
            from: "private var sidebarPanel: some View {",
            to: "private var noteList: some View {"
        )
        precondition(panel.contains("if !selection.showsSelectionUI {\n                floatingRecordButton"))
        precondition(source.contains(".padding(.bottom, (selection.showsSelectionUI ? 6 : 72)"))
    }

    private static func testEmptyHistoryShowsOneEmptyState(_ source: String) {
        let listEmpty = block(
            source,
            from: "private var emptyListState: some View {",
            to: "// MARK: - Detail"
        )
        // The sidebar shows one quiet line; the detail pane has the icon and hint.
        precondition(listEmpty.contains("NoteEmptyStateCopy.noRecordingsListLine"))
        precondition(!listEmpty.contains("Image(systemName:"))
        precondition(!listEmpty.contains("No Recordings"))
        let detailEmpty = block(
            source,
            from: "private var emptyDetailNoRecordings: some View {",
            to: "// MARK: - Horizontally Scrollable Title Field"
        )
        precondition(detailEmpty.contains("systemImage: \"mic\""))
        precondition(detailEmpty.contains("NoteEmptyStateCopy.noRecordingsDetail(mentionsShortcut: true)"))
    }

    private static func testRetryWithoutReadyModelUsesToast(
        _ source: String
    ) throws {
        let retryAction = block(
            source,
            from: "private func retryTranscription(afterDownload: Bool = false)",
            to: "private func showToast("
        )
        // An unready or unusable selected model opens the transcription
        // picker; only "no model at all" falls back to a toast.
        let pickerBranch = block(
            retryAction,
            from: "case .needsModelSelection, .needsProviderConfiguration:",
            to: "case .needsModelSetup:"
        )
        precondition(pickerBranch.contains("appState.noteBrowserRetryOptions(for: item)"))
        precondition(pickerBranch.contains("retryChoiceRequest = RetryChoiceRequest(options: options)"))
        precondition(!pickerBranch.contains("appState.openProviderSettings()"))
        let setupBranch = block(
            retryAction,
            from: "case .needsModelSetup:",
            to: "case .noAudio:"
        )
        precondition(setupBranch.contains("showToast("))
        precondition(setupBranch.contains("Set up a model in Settings to retry transcription."))

        // Retrying covers the body with a loading layer instead of replacing it.
        precondition(source.contains("if showsWorkOverText, selectedContentMode == .transcript || !showsSummaryTab {\n                retryingOverlay"))
        precondition(source.contains(".overlay {\n                        workOverlay"), "the capsule covers the content")
        let sharedStatusView = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteWorkStatusView.swift", encoding: .utf8)) ?? ""
        precondition(sharedStatusView.contains(".fill(QuillColor.surfaceNote(for: colorScheme).opacity(QuillOpacity.statusWash))"))
        // The wash is the note page token, which on the Mac is still the
        // system text background (#697), so the Mac look is unchanged.
        let tokensSource = (try? String(contentsOfFile: "Packages/QuillDesignTokens/Sources/QuillDesignTokens.swift", encoding: .utf8)) ?? ""
        let surfaceNote = tokensSource.range(of: "public static func surfaceNote(").map { String(tokensSource[$0.lowerBound...].prefix(400)) } ?? ""
        precondition(surfaceNote.contains("#if os(macOS)"), "surfaceNote branches per platform")
        precondition(surfaceNote.contains("Color(nsColor: .textBackgroundColor)"), "the Mac keeps the system text background")
        // The Mac's overlays keep the centred capsule; `.top` is the iPhone's.
        precondition(sharedStatusView.contains("placement: Placement = .center"))
        precondition(!source.contains("placement: .top"))

        // The layer says "Post-processing…" while a retry cleans up its transcript.
        precondition(source.contains("appState.postProcessingNoteIDs.contains(item.id)"))
        precondition(source.contains("NoteWorkStatusOverlay(workStatusPresentation(retryingWorkStatus))"))
        // #262: making a summary uses the same layer, not a banner of its own.
        precondition(source.contains("NoteWorkStatusOverlay(workStatusPresentation(summaryWorkStatus))"))
        let browserWorkStatus = (try? String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)) ?? ""
        precondition(source.contains("summaryEnvelope != nil ? .regeneratingSummary : .creatingSummary"))
        precondition(browserWorkStatus.contains(".transcriptionStarted(isAudioOnly ? .first : .retranscription"))

        // Retry state is published once per update, so the layer does not blink.
        let appStateSource = try String(contentsOfFile: "Sources/AppState.swift", encoding: .utf8)
        let applyState = block(
            appStateSource,
            from: "private func applyTranscriptionRetryWorkflowState(",
            to: "private func applyHistoryWorkflowEvent("
        )
        precondition(!applyState.contains("retryingItemIDs.subtract("))
        precondition(!applyState.contains("retryingItemIDs.formUnion("))
        precondition(applyState.contains("retryingItemIDs = retryingIDs"))
        precondition(applyState.contains("cloudTranscriptionProgressByHistoryID = progressByHistoryID"))
        precondition(appStateSource.contains("? self?.beginPostProcessing(noteID: retryNoteID, intent: capturedIntent)"))
        precondition(appStateSource.contains("self?.endPostProcessing(noteID: retryNoteID, stopSwitch: stopSwitch)"))

        // The Settings run log offers the same picker when retry needs a model.
        let settingsSource = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        precondition(settingsSource.contains("retryChoiceRequest = RetryChoiceRequest(options: options)"))
        precondition(settingsSource.contains("appState.retryTranscription(item: item, choice: choice)"))
    }

    private static func testInputPickerSwitchesActiveRecordingInput(
        _ source: String
    ) throws {
        let inputPickerMenu = block(
            source,
            from: "private var inputPickerMenu: some View {",
            to: "private var sidebarPanel: some View {"
        )
        precondition(inputPickerMenu.contains("InputMenuCatcher(configuration:"))
        precondition(inputPickerMenu.contains("AudioRecordingSource.allCases.map"))
        precondition(inputPickerMenu.contains("onSelectSource: appState.selectAudioSource(withID:)"))
        precondition(inputPickerMenu.contains("onSelectMicrophone: appState.selectMicrophoneDevice"))
        precondition(inputPickerMenu.contains("selectedSourceID: appState.selectedAudioSourceID"))
        precondition(inputPickerMenu.contains("selectedMicrophoneID: appState.selectedMicrophoneDeviceID"))
        precondition(inputPickerMenu.contains("microphoneSelectionEnabled: !appState.isRecording"))
        precondition(inputPickerMenu.contains("filter { !appState.isAudioSourceSelectable($0) }"))
    }

    /// Note detail controls are real controls for Tab and VoiceOver, and
    /// informational ones are read in words (#390).
    private static func testNoteDetailAccessibility(_ source: String) throws {
        // The meta line is the shared view (#736 step 9): plain text with
        // tooltips, read once in words.
        let metaLineView = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteDetailMetaLine.swift", encoding: .utf8)) ?? ""
        precondition(!metaLineView.contains("Button("), "Metadata tags are plain text, not no-op buttons")
        precondition(metaLineView.contains("content.help(Text(verbatim: text))"))
        precondition(metaLineView.contains(".accessibilityElement(children: .ignore)"))
        precondition(!source.contains("Button(action: {})"), "No no-op buttons in the Note Browser")
        precondition(source.contains("NoteDetailMetaLine("))
        precondition(source.contains("accessibilityLabel: ([detailTimestamp, Self.spokenText(tags)]"))
        // The tags and their spoken words come from the shared NoteMetaTags.
        precondition(source.contains("NoteMetaTags.Spoken.transcriptionLanguageFormatKey"))
        precondition(source.contains("let recoveredText = localizedCatalogString(\"Recording recovered after an unexpected shutdown\")"))
        precondition(source.contains("+ (isRecoveredRecording ? [recoveredText] : [])"))
        precondition(source.contains("textView.setAccessibilityLabel(localizedCatalogString(\"Note Title\"))"))
        precondition(source.contains("textView.setAccessibilityPlaceholderValue(placeholder)"))
        // Tab leaves the one-line title instead of typing a tab.
        precondition(source.contains("override func insertTab(_ sender: Any?) {\n        window?.selectNextKeyView(sender)"))
        precondition(source.contains("override func insertBacktab(_ sender: Any?) {\n        window?.selectPreviousKeyView(sender)"))
        precondition(source.contains("textView.setAccessibilityLabel(localizedCatalogString(\"Transcript\"))"))
        precondition(source.contains(".announcement: localizedCatalogString(\"Copied\")"))

        let player = block(
            source,
            from: "struct NoteAudioPlayerView: View {",
            to: "private func seek(toFraction fraction: Double) {"
        )
        for expected in [
            "playLabel: Text(\"Play\")",
            "pauseLabel: Text(\"Pause\")",
            ".accessibilityLabel(Text(\"Playback position\"))",
            ".accessibilityAdjustableAction { direction in",
            ".onMoveCommand { direction in",
            ".accessibilityLabel(Text(\"Volume\"))",
            "private func seek(by seconds: TimeInterval) {"
        ] {
            precondition(player.contains(expected), "Missing audio player accessibility: \(expected)")
        }

        let card = try String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteAudioCard.swift", encoding: .utf8)
        precondition(card.contains(".accessibilityLabel(isPlaying ? pauseLabel : playLabel)"), "The play button names its action")

        let summary = try String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteSummaryParts.swift", encoding: .utf8)
        precondition(summary.contains(".accessibilityAddTraits(.isHeader)"), "Summary sections are headings")
    }

    /// The note list is reachable with Tab, ↑/↓ move the open note, the
    /// open row turns accent-colored while the list has focus, and each row
    /// reads as one element with its state in words (#389).
    private static func testNoteListKeyboardAndVoiceOver(_ source: String) {
        let headerButton = block(
            source,
            from: "private func headerIconButton(",
            to: "/// The first row shares the title bar"
        )
        precondition(!headerButton.contains(".focusable(false)"), "Search and Import are keyboard reachable")
        precondition(headerButton.contains(".accessibilityLabel(Text(help))"))
        for expected in [
            "@FocusState private var isNoteListFocused: Bool",
            ".focused($isNoteListFocused)",
            ".onMoveCommand { direction in\n                        moveListFocus(direction, proxy: proxy)",
            "isKeyboardHighlighted: isNoteListFocused",
            ".accessibilityAction(named: Text(\"Select\"))",
            ".accessibilityAction(named: Text(\"Delete…\"))",
            "isKeyboardHighlighted: isKeyboardHighlighted,",
            "NoteListRowAccessibility.label(",
            ".accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)",
            // The moved-to row stays visible between the header and Record button.
            "proxy.scrollTo(nextID, anchor: .center)",
            // A dot matching the accent color stays visible on the focused row.
            ".strokeBorder(Color.white.opacity(0.9), lineWidth: 1)"
        ] {
            precondition(source.contains(expected), "Missing note list accessibility: \(expected)")
        }
    }

    private static func testInputMenuCatcherDisablesAndLocalizesSources(
        _ source: String
    ) throws {
        let catcher = block(
            source,
            from: "private struct InputMenuCatcher: NSViewRepresentable {",
            to: "@objc private func pickSource("
        )
        // NSMenu defaults to auto-enabling every item with a valid target/action,
        // which would mask our disabled source; turn that off so isEnabled sticks.
        precondition(catcher.contains("menu.autoenablesItems = false"))
        precondition(catcher.contains("private var configuration: AudioInputMenuConfiguration?"))
        precondition(catcher.contains("item.isEnabled = !configuration.disabledSourceIDs.contains(option.id)"))
        precondition(catcher.contains("item.isEnabled = configuration.microphoneSelectionEnabled"))
        // Quill-authored labels must be localized; real device names stay verbatim.
        precondition(catcher.contains("option.isStaticQuillName"))
        precondition(catcher.contains("localizedCatalogString(option.name)"))
        precondition(catcher.contains(": option.name"))
        precondition(catcher.contains("final class CatcherView: MenuButtonCatcherView {"))
        precondition(catcher.contains("menuAccessibilityValue = configuration.accessibilityValue"))
    }

    /// The source pill opens its menu from the keyboard and VoiceOver too, not
    /// only on a click. The model pill is a plain button, which has both.
    private static func testMenuPillsAreKeyboardAndVoiceOverAccessible(
        _ source: String
    ) {
        let base = block(
            source,
            from: "class MenuButtonCatcherView: NSView {",
            to: "/// Transparent click target that pops up a native NSMenu of audio inputs."
        )
        for expected in [
            "override var acceptsFirstResponder: Bool { isMenuEnabled }",
            "isMenuEnabled && NSApp.isFullKeyboardAccessEnabled",
            "case 49, 36, 76, 125: // Space, Return, Enter, Down Arrow",
            "override func drawFocusRingMask()",
            "override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }",
            "override func accessibilityLabel() -> String? { menuAccessibilityLabel }",
            "override func accessibilityValue() -> Any? { menuAccessibilityValue }",
            "override func accessibilityPerformPress() -> Bool {"
        ] {
            precondition(base.contains(expected), "Missing menu pill accessibility: \(expected)")
        }
        precondition(source.contains("accessibilityLabel: localizedCatalogString(\"Audio Source\")"))
        let model = block(
            source,
            from: "private var modelButton: some View {",
            to: "/// \"3 selected\", shown beside Select All in selection mode."
        )
        precondition(model.contains("Button { showsModelPopover.toggle() } label: {"))
        precondition(model.contains(".accessibilityLabel(Text(\"Models\"))"))
        precondition(model.contains(".accessibilityValue(Text(verbatim: transcriptionSelectionDetailLabel))"))
        precondition(source.contains("accessibilityValue: audioInputSummary"))
    }

    private static func testAudioOnlyNoteUsesDedicatedNormalState() throws {
        let source = try String(contentsOfFile: "Sources/NoteBrowserView.swift", encoding: .utf8)
        precondition(source.contains("item.machineStatus == .audioOnly"))
        precondition(
            source.components(separatedBy: "localizedCatalogString(\"Audio only\")").count >= 2
        )
        precondition(!source.contains("Text(\"Audio only\")"))
        precondition(source.contains("Text(\"Audio recording\")"))
        // The meta line's "Audio only" tag and its "Audio-only recording"
        // tooltip come from the shared NoteMetaTags (NoteMetaTagsTests).
        precondition(source.contains("isAudioOnly: isAudioOnly,"))
        let badges = block(source, from: "private var metadataLine: some View {", to: "// MARK: Content")
        precondition(badges.contains("help: localizedCatalogString($0.helpKey)"), "each tag keeps its tooltip")
        precondition(badges.contains("case .key(let key): return localizedCatalogString(key)"), "\"Audio only\" is translated")
        precondition(badges.contains("localizedCatalogFormat(NoteMetaTags.Spoken.transcriptionLanguageFormatKey, code)"))
        precondition(source.contains("Saved without transcription. You can transcribe it later."))
        // The toolbar's Transcribe label comes from the shared table (#697).
        let sharedWorkStatus = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteWorkStatus.swift", encoding: .utf8)) ?? ""
        precondition(sharedWorkStatus.contains("case .transcribe: return \"Transcribe audio\""))
        precondition(source.contains(".fill(Color.accentColor.opacity(QuillOpacity.statusDisc))"))
        precondition(source.contains(".foregroundStyle(Color.accentColor.opacity(QuillOpacity.statusGlyph))"))

        let row = block(
            source,
            from: "private struct NoteListRow: View",
            to: "// MARK: - Note Detail View"
        )
        let header = block(
            row,
            from: "NoteListRowContent(",
            to: "} status: {"
        )
        precondition(header.contains("if displayData.rowState.showsAudioOnlyBadge"))
        precondition(header.contains("localizedCatalogString(\"Audio only\")"))
        // An audio-only note draws the done dot (`NoteListRowState.dotRole`).
        let doneDot = block(
            row,
            from: "switch displayData.rowState.dotRole {",
            to: "case .recording:"
        )
        precondition(doneDot.contains(".fill(QuillColor.statusDone)"))
        precondition(!doneDot.contains(".fill(Color.blue)"))
    }

    private static func testRecoveryImportPreservesSelectedListPosition(
        _ source: String
    ) throws {
        let selectionUpdate = block(
            source,
            from: ".onReceive(appState.$pipelineHistory) { newHistory in",
            to: "private var historyUnavailableView: some View"
        )
        try expect(
            selectionUpdate.contains("let isRecoveryImport = appState.isHistoryRecoveryOperationInProgress")
                && selectionUpdate.contains("isRecoveryImport: isRecoveryImport")
                && selectionUpdate.contains("case .keep(let restoreScroll):")
                && selectionUpdate.contains("scheduleRecoveryScrollRestore(for: current)"),
            "Recovery imports schedule the existing selection as the list restore anchor"
        )

        let restore = block(
            source,
            from: "private func restoreRecoveryScrollPosition(",
            to: "private var transcriptionSelectionLabel: String"
        )
        try expect(
            restore.contains("filteredHistory.contains(where: { $0.id == request.itemID })")
                && restore.contains("DispatchQueue.main.async")
                && restore.contains("proxy.scrollTo(request.itemID, anchor: .center)"),
            "scroll restoration keeps an active search filter unchanged and scrolls asynchronously"
        )

        let reader = block(
            source,
            from: "ScrollViewReader { proxy in",
            to: "private var searchField: some View {"
        )
        try expect(
            reader.contains(".id(item.id)")
                && reader.contains(".onChange(of: recoveryScrollRestoreRequest?.id)")
                && reader.contains("restoreRecoveryScrollPosition(")
                && reader.contains("request: recoveryScrollRestoreRequest"),
            "ScrollViewReader observes the scheduled recovery request and restores the matching row"
        )
    }

    /// #395: Reduce Motion, Increase Contrast, Differentiate Without Color,
    /// and Reduce Transparency each change the Note Browser only when on.
    private static func testNoteBrowserRespectsDisplayPreferences(_ source: String) {
        // Reduce Motion: the list spinner stops turning. It is shared with
        // the iPhone row now (#736 step 9).
        guard let parts = try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteListRowParts.swift", encoding: .utf8) else {
            preconditionFailure("NoteListRowParts.swift not found")
        }
        let spinner = block(parts, from: "public struct NoteRowSpinner: View {", to: "\n}\n")
        // The angle follows the clock, so a row that scrolls away and back
        // keeps turning (review on quill-universal-private, 2026-12-12).
        precondition(spinner.contains("TimelineView(.animation)"))
        precondition(!spinner.contains("repeatForever"))
        precondition(spinner.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        precondition(spinner.contains("if reduceMotion {"))
        precondition(spinner.contains("Image(systemName: \"hourglass\")"))

        // #537: a live recording adds nothing to the detail header, so the
        // metadata line keeps its layout when recording starts and stops.
        let indicator = block(source, from: "private var metadataLine: some View {", to: "/// The shared tag rules")
        precondition(!indicator.contains("isLiveRecording"))
        // #578: nor does work in progress, which the transcript overlay and
        // the empty body show instead.
        precondition(!indicator.contains("ProgressView"))
        precondition(source.contains("if showsWorkOverText, selectedContentMode == .transcript || !showsSummaryTab {\n                retryingOverlay"))
        precondition(source.contains(".overlay {\n                        workOverlay"), "the capsule covers the content")
        precondition(source.contains("} else if noteWork.transcription == .recovering {\n                retryingOverlay"))
        precondition(source.contains("} else if isCloudTranscribing\n"))
        precondition(!source.contains("LiveRecordingBadge"))

        // Increase Contrast: row date, badges, and detail metadata strengthen.
        let row = block(source, from: "private struct NoteListRow: View {", to: "struct SidebarCapsuleButtonStyle")
        precondition(row.contains("@Environment(\\.colorSchemeContrast) private var colorSchemeContrast"))
        precondition(row.contains(": Color.secondary.opacity(metaOpacity(0.7))"))
        // The row draws from the shared tokens (#736 step 5), not literals;
        // its badge, spacing and card come from QuillNoteUI (#736 step 9).
        let rowOnly = block(source, from: "private struct NoteListRow: View {", to: "/// Neutral capsule matching the sidebar")
        for token in [
            "NoteRowBadge(", ".noteListRowCard(", "NoteListRowLayout.horizontalPadding",
            "NoteListRowContent(", "fonts: .mac,",
            // Caught in review: with the fixed frame gone, a top-aligned row
            // put the selection checkbox at the top instead of the middle.
            "HStack(alignment: .center, spacing: NoteListRowLayout.checkboxSpacing)", "noteWorkBoard.work(for: displayData.id.uuidString).status?.progress?.fraction",
            "showsArrivalTint: isJustArrived && !isSelected && selectionMark == nil",
        ] {
            precondition(rowOnly.contains(token), "NoteListRow should use \(token)")
        }
        for token in [
            "QuillColor.fillBadge", "QuillColor.fillHover", "QuillColor.strokeHover",
            "QuillColor.fillSelected", "QuillColor.strokeSelected", "QuillColor.accentHighlight",
            "QuillColor.accentTintArrived", "QuillShadow.rowSelected", "QuillRadius.radius8",
            ".quillTextStyle(.badgeLabel)", "NoteListRowHeightTemplate(fonts: fonts)",
            "NoteListRowMetaStrut(fonts: fonts)", ".textCase(.uppercase)",
            ".lineLimit(NoteListRowLayout.previewLineLimit)", ".opacity(preview.isEmpty ? 0 : 1)",
            "QuillContrast.fillOpacity(tint.opacity, increased: colorSchemeContrast == .increased)",
        ] {
            precondition(parts.contains(token), "the shared row parts should use \(token)")
        }
        precondition(!rowOnly.contains("Color.white.opacity(0.07)"))
        precondition(!rowOnly.contains("cornerRadius: 8)"))
        let detail = block(source, from: "private struct NoteDetailView: View {", to: "private struct SummaryIssueViewAction")
        precondition(detail.contains("@Environment(\\.colorSchemeContrast) private var colorSchemeContrast"))
        let metaLineView = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteDetailMetaLine.swift", encoding: .utf8)) ?? ""
        // The meta line's colors are the iPhone's on both apps (#736 step 9,
        // 2026-12-12): secondary, an inactive chip at 0.5 / 0.7, and both
        // strengthen under Increase Contrast.
        precondition(metaLineView.contains("QuillContrast.opacity(0.5, increased: increased) / QuillContrast.opacity(0.7, increased: increased)"))
        precondition(metaLineView.contains("@Environment(\\.colorSchemeContrast) private var colorSchemeContrast"))
        precondition(!detail.contains(".foregroundStyle(.quaternary)"))

        // Differentiate Without Color: failed gets a symbol only when on; the
        // default red dot stays.
        precondition(row.contains("@Environment(\\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor"))
        precondition(row.contains(
            "case .failure:\n            if differentiateWithoutColor {\n"
                + "                // Differentiate Without Color"
        ))
        precondition(row.contains("Image(systemName: \"exclamationmark.triangle.fill\")"))
        precondition(row.contains(
            "            } else {\n                Circle()\n                    .fill(QuillColor.statusRecording)\n"
                + "                    .frame(width: QuillControlSize.statusDot, height: QuillControlSize.statusDot)"
        ))

        // Reduce Transparency: sidebar, header, and floating toolbars are opaque.
        let materialSwaps = source.components(
            separatedBy: "QuillTransparency.background(.ultraThinMaterial, reduceTransparency: reduceTransparency)"
        ).count - 1
        precondition(materialSwaps == 3, "Header, sidebar, and multi-select delete button")
        precondition(!source.contains(".background(.ultraThinMaterial)"))
        // The note toolbar is the shared QuillNoteUI view (#697): it fills
        // the capsule with the color the Note Browser passes, the same one.
        precondition(detail.contains("opaqueBackground: QuillTransparency.opaqueBackgroundColor"))
        let sharedToolbarSource = (try? String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteFloatingToolbar.swift", encoding: .utf8)) ?? ""
        precondition(sharedToolbarSource.contains("if reduceTransparency {\n            Capsule().fill(opaqueBackground)"))
    }

    private static func expect(
        _ condition: @autoclosure () -> Bool,
        _ message: String
    ) throws {
        guard condition() else { throw NoteBrowserSourceTestFailure(message) }
    }

    private static func block(
        _ source: String,
        from startMarker: String,
        to endMarker: String
    ) -> String {
        guard let start = source.range(of: startMarker),
              let end = source.range(
                of: endMarker,
                range: start.upperBound..<source.endIndex
              ) else {
            preconditionFailure("Expected source block from \(startMarker) to \(endMarker)")
        }
        return String(source[start.lowerBound..<end.lowerBound])
    }
    /// #628: the processing spinner is named for what it shows, Settings
    /// cards draw their fill and edge in one shape, and explanatory text
    /// uses `.secondary` (tertiary is below 4.5:1, kept for decoration).
    private static func testDesignCleanup628(_ noteBrowser: String) throws {
        precondition(!noteBrowser.contains("YellowSpinner"))
        precondition(!noteBrowser.contains("ProcessingSpinner"), "the spinner is QuillNoteUI's NoteRowSpinner (#736 step 9)")
        precondition(noteBrowser.contains("NoteRowWorkIndicator("))
        let settings = try String(contentsOfFile: "Sources/SettingsView.swift", encoding: .utf8)
        let card = block(settings, from: "struct SettingsCard<Content: View>: View {", to: "private let iso8601DayFormatter")
        precondition(card.contains(".quillCardSurface("))
        precondition(!card.contains(".cornerRadius("))
        // Light and dark row text and the toolbar hover edge come from tokens.
        precondition(!noteBrowser.contains("colorScheme == .dark ?"))
        let toolbar = try String(contentsOfFile: "Packages/QuillNoteUI/Sources/NoteFloatingToolbar.swift", encoding: .utf8)
        precondition(!toolbar.contains("colorScheme == .dark ?"))
        let explanatory: [(file: String, text: String)] = [
            ("Sources/SettingsView.swift", "Text(\"Click 'Add Macro' to define your first voice macro.\")\n                        .font(.caption)\n                        .foregroundStyle(.secondary)"),
            ("Sources/SettingsView.swift", "most recent runs are kept.\")\n                        .font(.caption)\n                        .foregroundStyle(.secondary)"),
            ("Sources/RecentlyDeletedNotesSection.swift", "Text(\"No recently deleted notes\")\n                    .font(.caption)\n                    .foregroundStyle(.secondary)"),
            ("Sources/AudioImportCalendarSection.swift", "Text(verbatim: detail)\n                        .font(.system(size: 10))\n                        .foregroundStyle(.secondary)"),
            ("Sources/QuillUserIssueView.swift", "Text(presentation.body)\n                .quillTextStyle(.emptyDetail)\n                .foregroundStyle(.secondary)"),
            ("Sources/NoteBrowserView.swift", "Text(verbatim: localizedCatalogString(NoteEmptyStateCopy.noRecordingsListLine))\n                .quillTextStyle(.emptyDetail)\n                .foregroundStyle(.secondary)"),
            ("Sources/NoteBrowserView.swift", "Text(verbatim: appState.activeRecordingNoteHint)\n                    .quillTextStyle(.emptyDetail)\n                    .foregroundStyle(.secondary)"),
            ("Sources/NoteBrowserView.swift", "Text(\"Saved without transcription. You can transcribe it later.\")\n                    .quillTextStyle(.emptyDetail)\n                    .foregroundStyle(.secondary)"),
            ("Packages/QuillNoteUI/Sources/NoteEmptyState.swift", "// Explanatory text: tertiary is below 4.5:1 (#628).\n                    .foregroundStyle(.secondary)"),
        ]
        for item in explanatory {
            let source = try String(contentsOfFile: item.file, encoding: .utf8)
            precondition(source.contains(item.text), "\(item.file) explanatory text should be secondary")
        }
    }

}

private struct NoteBrowserSourceTestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }

}
