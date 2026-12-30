import SwiftUI
import UserNotifications
import AVFoundation
import UniformTypeIdentifiers
import QuillUserIssueCore
import QuillSummaryFormatCore
import QuillSummaryGenerationCore
import QuillAudioLevelCore
import QuillNoteCore
import QuillNoteSyncCore
import QuillNoteUI
import QuillDesignTokens

// MARK: - Audio Import

private struct PendingAudioImport: Identifiable {
    let id = UUID()
    let fileURL: URL
    let currentChoice: TranscriptionBackendChoice
    let apiStandardModelID: String
    let apiStandardModelIDs: [String]
    let hasAPIKey: Bool
    let hasNativeLocalWhisperModel: Bool
    let legacyLocalWhisperModels: [TranscriptionModel]
    let localAIModels: [AudioImportLocalAIModel]
    let fileSizeBytes: Int64?
    let calendarModel: AudioImportCalendarModel
    /// A file Voice Memos promised on a drop is written here; the folder is
    /// removed once the file is copied into the note or the import is cancelled.
    let promiseFolder: URL?

    init(
        fileURL: URL,
        currentChoice: TranscriptionBackendChoice,
        apiStandardModelID: String,
        apiStandardModelIDs: [String],
        hasAPIKey: Bool,
        hasNativeLocalWhisperModel: Bool,
        legacyLocalWhisperModels: [TranscriptionModel],
        localAIModels: [AudioImportLocalAIModel],
        calendarModel: AudioImportCalendarModel,
        promiseFolder: URL? = nil
    ) {
        self.calendarModel = calendarModel
        self.promiseFolder = promiseFolder
        self.fileURL = fileURL
        self.currentChoice = currentChoice
        self.apiStandardModelID = apiStandardModelID
        self.apiStandardModelIDs = apiStandardModelIDs
        self.hasAPIKey = hasAPIKey
        self.hasNativeLocalWhisperModel = hasNativeLocalWhisperModel
        self.legacyLocalWhisperModels = legacyLocalWhisperModels
        self.localAIModels = localAIModels
        let accessGranted = fileURL.startAccessingSecurityScopedResource()
        self.fileSizeBytes = accessGranted ? AppState.fileSizeBytes(for: fileURL) : nil
        if accessGranted {
            fileURL.stopAccessingSecurityScopedResource()
        }
    }

    var options: AudioImportOptions {
        AudioImportOptions(
            fileExtension: fileURL.pathExtension,
            currentChoice: currentChoice,
            apiStandardModelID: apiStandardModelID,
            apiStandardModelIDs: apiStandardModelIDs,
            fileSizeBytes: fileSizeBytes,
            hasAPIKey: hasAPIKey,
            hasNativeLocalWhisperModel: hasNativeLocalWhisperModel,
            legacyLocalWhisperModels: legacyLocalWhisperModels,
            localAIModels: localAIModels,
            nativeWhisperModelID: NativeWhisperModelCatalog.recommended.id,
            nativeWhisperDisplayName: NativeWhisperModelCatalog.recommended.displayName
        )
    }
}

/// The import sheet: transcription choice plus the calendar event section,
/// with the file's recording time beside its name.
private struct AudioImportSheet: View {
    @EnvironmentObject var appState: AppState
    let request: PendingAudioImport
    @ObservedObject var calendarModel: AudioImportCalendarModel
    let onConfirm: (TranscriptionBackendChoice) -> Void
    let onOpenProviderSettings: () -> Void
    let onCancel: () -> Void

    var body: some View {
        TranscriptionChoiceSheet(
            title: "Import Audio File",
            subtitle: request.fileURL.lastPathComponent,
            subtitleDetail: calendarModel.headerDetail,
            showsSettingNote: false,
            options: request.options,
            fallbackChoice: .apiStandard(modelID: request.apiStandardModelID),
            accessory: AnyView(
                AudioImportCalendarSection(model: calendarModel)
                    .environmentObject(appState)
            ),
            isConfirmEnabled: calendarModel.isReadyToConfirm,
            onConfirm: onConfirm,
            onOpenProviderSettings: onOpenProviderSettings,
            onCancel: onCancel
        )
    }
}

/// Picks the model for one transcription the user starts by hand: an audio
/// import, or transcribing a saved note when no usable model is selected.
/// The choice applies to that transcription only.
struct TranscriptionChoiceSheet: View {
    let title: LocalizedStringKey
    let subtitle: String
    let subtitleDetail: String?
    let accessory: AnyView?
    let isConfirmEnabled: Bool
    let showsSettingNote: Bool
    let options: AudioImportOptions
    let onConfirm: (TranscriptionBackendChoice) -> Void
    let onOpenProviderSettings: () -> Void
    let onCancel: () -> Void

    @State private var selectedChoice: TranscriptionBackendChoice

    init(
        title: LocalizedStringKey,
        subtitle: String,
        subtitleDetail: String? = nil,
        showsSettingNote: Bool,
        options: AudioImportOptions,
        fallbackChoice: TranscriptionBackendChoice,
        accessory: AnyView? = nil,
        isConfirmEnabled: Bool = true,
        onConfirm: @escaping (TranscriptionBackendChoice) -> Void,
        onOpenProviderSettings: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleDetail = subtitleDetail
        self.accessory = accessory
        self.isConfirmEnabled = isConfirmEnabled
        self.showsSettingNote = showsSettingNote
        self.options = options
        self.onConfirm = onConfirm
        self.onOpenProviderSettings = onOpenProviderSettings
        self.onCancel = onCancel
        _selectedChoice = State(initialValue: options.defaultChoice ?? fallbackChoice)
    }

    private var cloudRows: [TranscriptionChoiceDisplay] {
        options.displayRows.filter { $0.choice.usesCloudAPI }
    }

    private var onThisMacRows: [TranscriptionChoiceDisplay] {
        options.displayRows.filter { !$0.choice.usesCloudAPI }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: QuillSpacing.space16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 18, weight: .semibold))
                Text(verbatim: subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitleDetail {
                    Text(verbatim: subtitleDetail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if showsSettingNote {
                Label(
                    "The selected model is used for this transcription only. Your transcription setting stays the same.",
                    systemImage: "info.circle"
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if options.supportedChoices.isEmpty {
                Text("No transcription model is ready. Set one up in Settings, then try again.")
                    .font(.system(size: 12))
                    .foregroundStyle(QuillColor.issueError)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !options.isChoiceReady(selectedChoice) {
                Label(
                    "Add an API key to transcribe this file with the selected Cloud model.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.system(size: 12))
                .foregroundStyle(QuillColor.statusProcessing)
                .fixedSize(horizontal: false, vertical: true)
            }

            if let accessory {
                accessory
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Transcription Method")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !cloudRows.isEmpty {
                    section("Cloud", rows: cloudRows)
                }
                if !onThisMacRows.isEmpty {
                    section("On This Mac", rows: onThisMacRows)
                }
            }

            HStack {
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if options.isChoiceReady(selectedChoice) {
                    Button("Transcribe") { onConfirm(selectedChoice) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .disabled(!isConfirmEnabled)
                } else {
                    Button("Open Provider Settings") {
                        onOpenProviderSettings()
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        options.supportedChoices.isEmpty
                            || !options.supportedChoices.contains(selectedChoice)
                    )
                }
            }
        }
        .padding(24)
        .frame(width: 420)
        .clearsInitialFocus()
    }

    private func section(
        _ heading: LocalizedStringKey,
        rows: [TranscriptionChoiceDisplay]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
            ForEach(rows) { display in
                Button {
                    selectedChoice = display.choice
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: selectedChoice == display.choice ? "largecircle.fill.circle" : "circle")
                            .opacity(display.isAvailable ? 1 : 0.45)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: display.localizedCompactLabel())
                                .opacity(display.isAvailable ? 1 : 0.45)
                            // Only the radio and name dim; the reason stays readable.
                            if let unavailableReason = display.unavailableReason {
                                Text(display.localizedUnavailableReason() ?? unavailableReason)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
                .disabled(!display.isAvailable)
            }
        }
    }
}

// MARK: - Note Browser View

private struct NoteListTopOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = min(value, nextValue())
    }
}

/// Hides the focus ring where focus is shown another way, such as the
/// accent-colored open row in the note list. macOS 13 keeps the ring.
private struct NoFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

private struct DimmedWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : 0.35)
    }
}

struct RetryChoiceRequest: Identifiable {
    let id = UUID()
    let options: AudioImportOptions
}

private struct RecoveryScrollRestoreRequest: Identifiable {
    let id = UUID()
    let itemID: UUID
}

struct NoteBrowserView: View {
    @EnvironmentObject var appState: AppState
    @State private var selection = NoteSelection()
    @State private var titleBarExtraHeight: CGFloat = 0
    @State private var pendingDeletionIDs: [UUID] = []
    /// A short notice when a deletion has to wait, such as for Recover Again.
    @State private var deletionNotice: String?
    @State private var deletionNoticeID: UUID?
    @State private var showDeletionConfirmation = false
    @State private var searchText = ""
    @State private var searchMatcher = NoteSearchMatcher()
    @State private var knownHistoryIDs: Set<UUID> = []
    /// Bumped when notes arrive, so only arrivals animate the list (#542).
    @State private var arrivalAnimationToken = 0
    @State private var browserWindow = NoteBrowserWindowReference()
    /// Notes that just arrived, highlighted briefly, each with the arrival
    /// that highlighted it so an earlier timer can't clear a later arrival.
    @State private var highlightedArrivals: [UUID: Int] = [:]
    /// False until the list first appears, so the first load doesn't animate.
    @State private var hasLoadedHistory = false
    /// Every note this list has had, search-hidden or not, plus Recently
    /// Deleted when it opened, so a note that comes back isn't new.
    @State private var seenHistoryIDs: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The note that was open when the current search began, to return to
    /// if the search ends with no note open.
    @State private var noteOpenBeforeSearch: UUID?
    @State private var isSearchSessionActive = false
    /// The note the search opened on its own, as opposed to one the person
    /// picked, so clearing the search can go back to the earlier note.
    @State private var noteOpenedBySearch: UUID?
    /// Set while the search moves the open note, so the detail pane being
    /// rebuilt doesn't close the search or leave it without focus.
    @State private var isMovingOpenNoteForSearch = false
    @State private var recoveryScrollRestoreRequest: RecoveryScrollRestoreRequest?
    @State private var pendingAudioImport: PendingAudioImport?
    /// The drop zone shown while a file is dragged onto the window (#703).
    @State private var audioDropTarget: AudioFileDrop.Target?
    /// Shown once the import sheet closes, so the sheet doesn't hide it.
    @State private var audioDropSkippedNotice: String?
    @State private var isSearchOpen = false
    @FocusState private var isSearchFieldFocused: Bool
    @State private var noteListTopOffset: CGFloat = 0
    @State private var sidebarHeaderHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var increasesContrast: Bool { colorSchemeContrast == .increased }

    private var filteredHistory: [PipelineHistoryItem] {
        guard !searchText.isEmpty else {
            searchMatcher.clearCache()
            return appState.pipelineHistory
        }
        searchMatcher.retainCache(for: Set(appState.pipelineHistory.map(\.id)))
        return appState.pipelineHistory.filter(matchesSearch)
    }

    private func matchesSearch(_ item: PipelineHistoryItem) -> Bool {
        searchMatcher.matches(item, query: searchText)
    }

    private var isSearchActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Keeps the open note in step with the search results: a note that is
    /// no longer a result gives way to the first result, or to none, and
    /// clearing the search returns to the note open before it.
    private func keepOpenNoteInSearchResults() {
        if isSearchActive {
            if !isSearchSessionActive {
                isSearchSessionActive = true
                noteOpenBeforeSearch = selectedItemID
            }
            let focused = NoteSelection.focusedID(
                forSearchResults: filteredHistory.map(\.id),
                current: selectedItemID
            )
            if focused != selectedItemID {
                openNoteForSearch(focused)
                noteOpenedBySearch = focused
            }
        } else if isSearchSessionActive {
            isSearchSessionActive = false
            let focused = NoteSelection.focusedIDAfterClearingSearch(
                current: selectedItemID,
                currentWasOpenedBySearch: selectedItemID == noteOpenedBySearch,
                openBeforeSearch: noteOpenBeforeSearch,
                in: appState.pipelineHistory.map(\.id)
            )
            endSearchSession()
            if focused != selectedItemID {
                openNoteForSearch(focused)
            }
        }
    }

    /// A row that arrives fades in where it lands, growing slightly, so it never
    /// seems to slide out from under the header. Removal is never animated by this.
    private var noteArrivalTransition: AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.96, anchor: .top).combined(with: .opacity), removal: .identity)
    }

    /// Animates the rows that just arrived into the list and highlights them
    /// for a moment, so it's clear which notes are new (#542).
    private func showArrivals(_ arrivedIDs: [UUID]) {
        guard !arrivedIDs.isEmpty else { return }
        arrivalAnimationToken &+= 1
        let arrival = arrivalAnimationToken
        for id in arrivedIDs {
            highlightedArrivals[id] = arrival
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(reduceMotion ? nil : QuillCurve.arrivalFade.animation) {
                for id in arrivedIDs where highlightedArrivals[id] == arrival {
                    highlightedArrivals[id] = nil
                }
            }
        }
    }

    /// Opens a note the person asked for here, only if `openWhenAsked` is
    /// still the open note, so a note picked while the import or recording
    /// start took its time stays.
    private func openChosenNote(_ id: UUID, ifStillOpen openWhenAsked: UUID?) {
        guard selectedItemID == openWhenAsked else { return }
        openChosenNote(id)
    }

    /// Opens a note the person asked for, an import or a recording they
    /// started, even while another note is open (#541, #549). A
    /// multi-selection stays, and an active search opens it only if it
    /// matches.
    private func openChosenNote(_ id: UUID) {
        guard !selection.showsSelectionUI, selectedItemID != id,
              let item = appState.pipelineHistory.first(where: { $0.id == id }),
              !isSearchActive || matchesSearch(item) else { return }
        openNoteForSearch(id)
        scheduleRecoveryScrollRestore(for: id)
    }

    /// Opens a note because of the search, keeping the typing in the search
    /// field: rebuilding the detail pane can take focus from it.
    private func openNoteForSearch(_ id: UUID?) {
        let keepsSearchFocus = isSearchFieldFocused
        if keepsSearchFocus {
            isMovingOpenNoteForSearch = true
        }
        selection.focus(id)
        guard keepsSearchFocus else { return }
        DispatchQueue.main.async {
            isSearchFieldFocused = true
            DispatchQueue.main.async {
                isMovingOpenNoteForSearch = false
            }
        }
    }

    private func endSearchSession() {
        isSearchSessionActive = false
        noteOpenBeforeSearch = nil
        noteOpenedBySearch = nil
    }

    /// The note shown in the detail pane when one note is selected.
    private var selectedItemID: UUID? { selection.focusedID }
    /// True while the note list has keyboard focus: ↑/↓ move the open note
    /// and the open row is drawn in the accent color, like Finder.
    @FocusState private var isNoteListFocused: Bool

    /// Opens the note above or below the open one and keeps it in view.
    private func moveListFocus(_ direction: MoveCommandDirection, proxy: ScrollViewProxy) {
        guard !selection.showsSelectionUI else { return }
        let ids = filteredHistory.map(\.id)
        guard !ids.isEmpty else { return }
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }
        let current = selectedItemID.flatMap { ids.firstIndex(of: $0) }
        let nextIndex = current.map { min(max($0 + step, 0), ids.count - 1) } ?? 0
        let nextID = ids[nextIndex]
        selection.click(
            nextID,
            modifier: .none,
            orderedIDs: ids,
            isSelectable: isBulkSelectable
        )
        // Center it: the header covers the list's top and the Record
        // button its bottom, so a row scrolled just into view can be hidden.
        withAnimation(QuillCurve.scrollToRow.animation) {
            proxy.scrollTo(nextID, anchor: .center)
        }
    }

    /// Which notes can join a selection. Callers ask about every visible
    /// note, so looking each one up in the history made a render O(n²)
    /// (#707). The check works the set out on its first question, once, and
    /// a caller that asks nothing pays nothing.
    private var isBulkSelectable: (UUID) -> Bool {
        let history = appState.pipelineHistory
        var selectableIDs: Set<UUID>?
        return { id in
            if selectableIDs == nil { selectableIDs = bulkSelectableIDs(in: history) }
            return selectableIDs!.contains(id)
        }
    }

    /// The first note with each id decides, as the old lookup did.
    private func bulkSelectableIDs(in history: [PipelineHistoryItem]) -> Set<UUID> {
        var seen: Set<UUID> = []
        var selectable: Set<UUID> = []
        for item in history where seen.insert(item.id).inserted && canJoinSelection(item) {
            selectable.insert(item.id)
        }
        return selectable
    }

    private func canJoinSelection(_ item: PipelineHistoryItem) -> Bool {
        // A note making its summary is busy too, so bulk delete never skips it silently.
        transcriptStatus(
            for: item,
            retrying: appState.retryingItemIDs,
            stoppedCloud: appState.stoppedCloudTranscriptionIDs
        ).joinsSelection(
            isMakingSummary: appState.meetingSummaryGeneratingNoteIDs.contains(item.id),
            isRecoveringRecording: appState.recoveringRecordingIDs.contains(item.id)
        )
    }

    private func handleRowClick(_ id: UUID) {
        // A note the person clicked is no longer "new".
        if highlightedArrivals[id] != nil {
            highlightedArrivals[id] = nil
        }
        let flags = NSEvent.modifierFlags
        let modifier: NoteSelectionModifier = flags.contains(.command)
            ? .toggle
            : flags.contains(.shift) ? .extend : .none
        selection.click(
            id,
            modifier: modifier,
            orderedIDs: filteredHistory.map(\.id),
            isSelectable: isBulkSelectable
        )
    }

    private func beginSelection(including id: UUID? = nil) {
        selection.beginSelectionMode()
        if let id, !selection.selectedIDs.contains(id) {
            selection.click(
                id,
                modifier: .none,
                orderedIDs: filteredHistory.map(\.id),
                isSelectable: isBulkSelectable
            )
        }
    }

    /// Select All, or Deselect All once every selectable visible note is
    /// selected. ⌘A always selects all.
    private var selectAllAction: NoteSelectAllAction {
        selection.selectAllAction(orderedIDs: filteredHistory.map(\.id), isSelectable: isBulkSelectable)
    }

    private func selectAllVisibleNotes() -> Bool {
        let ids = filteredHistory.map(\.id)
        let isSelectable = isBulkSelectable
        guard ids.contains(where: isSelectable) else { return false }
        selection.selectAll(orderedIDs: ids, isSelectable: isSelectable)
        return true
    }

    /// Asks to delete the multi-selection, or the clicked note when it is not part of it.
    private func requestDeletion(of id: UUID? = nil) {
        if let id, appState.recoveringRecordingIDs.contains(id) {
            showDeletionNotice(localizedCatalogString(
                "Can’t delete while recovering"
            ))
            return
        }
        if let id, appState.isRecordingInProgress(noteID: id) {
            showDeletionNotice(localizedCatalogString(
                "Can’t delete while recording"
            ))
            return
        }
        let ids: [UUID]
        if let id, !(selection.showsSelectionUI && selection.selectedIDs.contains(id)) {
            ids = [id]
        } else {
            ids = filteredHistory.map(\.id).filter { selection.selectedIDs.contains($0) }
        }
        guard !ids.isEmpty else { return }
        pendingDeletionIDs = ids
        showDeletionConfirmation = true
    }

    /// Deletes one note after the user confirmed. A settled note moves to
    /// Recently Deleted; a note still recording or processing is deleted for
    /// good, because its running work can't be put back.
    private func deleteConfirmedNote(_ id: UUID) {
        let nextID = NoteSelection.nextFocusedID(
            afterDeleting: [id],
            in: filteredHistory.map(\.id)
        )
        let wasChecked = selection.showsSelectionUI && selection.selectedIDs.contains(id)
        let wasFocused = selection.focusedID == id
        let movesToRecentlyDeleted = appState.canMoveHistoryEntryToRecentlyDeleted(id: id)
        if movesToRecentlyDeleted {
            appState.moveHistoryEntryToRecentlyDeleted(id: id)
        } else {
            appState.deleteHistoryEntry(id: id)
        }
        guard !appState.pipelineHistory.contains(where: { $0.id == id }) else { return }
        if movesToRecentlyDeleted {
            announceNoteDeletion(count: 1)
        }
        if wasChecked {
            selection.focus(nextID)
        } else if wasFocused, !selection.isSelectionModeRequested {
            // In selection mode the viewed note may be unchecked; keep the checked notes.
            selection.focus(nextID)
        }
    }

    private func performPendingDeletion() {
        let ids = pendingDeletionIDs
        pendingDeletionIDs = []
        guard !ids.isEmpty else { return }
        if ids.count == 1 {
            deleteConfirmedNote(ids[0])
            return
        }
        let nextID = NoteSelection.nextFocusedID(
            afterDeleting: Set(ids),
            in: filteredHistory.map(\.id)
        )
        let result = appState.deleteConfirmedHistoryEntries(ids: ids)
        announceNoteDeletion(count: result.deletedIDs.filter { id in
            appState.recentlyDeletedNotes.contains { $0.id == id }
        }.count)
        if result.failedIDs.isEmpty, result.skippedIDs.isEmpty {
            selection.focus(nextID)
        } else {
            selection.retainVisible(filteredHistory.map(\.id))
        }
    }

    private func handleKeyCommand(_ command: NoteBrowserKeyCommand) -> Bool {
        switch command {
        case .selectAll:
            return selectAllVisibleNotes()
        case .endSelection:
            guard selection.showsSelectionUI else { return false }
            selection.endSelectionMode()
            return true
        case .delete:
            guard selection.showsSelectionUI, !selection.selectedIDs.isEmpty else { return false }
            requestDeletion()
            return true
        }
    }

    /// The shared confirmation copy (QuillNoteCore), the same as the iPhone's.
    private var deletionConfirmation: NoteDeletionConfirmation {
        NoteDeletionConfirmation(
            count: pendingDeletionIDs.count,
            includesRecordingPieces: pendingDeletionIncludesRecordingPieces,
            includesUnrecovered: pendingDeletionIncludesUnrecoveredRecording,
            canMoveToRecentlyDeleted: pendingDeletionIDs.count == 1
                && appState.canMoveHistoryEntryToRecentlyDeleted(id: pendingDeletionIDs[0])
        )
    }

    private var deletionConfirmationTitle: Text {
        let confirmation = deletionConfirmation
        if case let .deleteNotes(count) = confirmation.title {
            return Text(localizedCatalogFormat(confirmation.titleKey, count))
        }
        return Text(localizedCatalogString(confirmation.titleKey))
    }

    /// Whether a note waiting to be deleted still holds the pieces of a
    /// recording that could not be recovered; they are deleted with it.
    private var pendingDeletionIncludesRecordingPieces: Bool {
        appState.pipelineHistory.contains {
            pendingDeletionIDs.contains($0.id) && $0.hasUnrecoveredRecordingPieces
        }
    }

    /// Whether a note waiting to be deleted is for a recording that could not
    /// be recovered. Such notes are deleted for good, not moved to Recently
    /// Deleted.
    private var pendingDeletionIncludesUnrecoveredRecording: Bool {
        appState.pipelineHistory.contains {
            pendingDeletionIDs.contains($0.id) && $0.unrecoveredRecordingContext != nil
        }
    }

    private func showDeletionNotice(_ message: String) {
        let id = UUID()
        deletionNoticeID = id
        deletionNotice = message
        announceDeletion(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard deletionNoticeID == id else { return }
            deletionNotice = nil
        }
    }

    private func noteDeletionToastMessage(count: Int) -> String {
        count == 1
            ? localizedCatalogString("Note deleted")
            : localizedCatalogFormat("%lld notes deleted", count)
    }

    /// Tells VoiceOver that notes moved to Recently Deleted. Nothing is shown:
    /// Recently Deleted can put them back, so no Cancel is offered.
    private func announceNoteDeletion(count: Int) {
        guard count > 0 else { return }
        announceDeletion(noteDeletionToastMessage(count: count))
    }

    private func announceDeletion(_ message: String) {
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ]
        )
    }

    #if QUILL_DESIGN_SHOTS
    /// Design screenshots only: the scene's empty selection or search.
    private func applyDesignSceneBrowserState() {
        guard let state = DesignSceneFixture.takePendingBrowserState() else { return }
        if state.clearsSelection { selection.focus(nil) }
        if let query = state.searchQuery {
            isSearchOpen = true
            searchText = query
        }
    }
    #endif

    /// Selects and scrolls to the note another window asked for, then
    /// clears the request.
    private func openRequestedNote() {
        guard let id = appState.noteBrowserOpenRequest else { return }
        // Cleared even when the note is gone (#543), so a later request for
        // the same note still changes the value and is handled.
        appState.noteBrowserOpenRequest = nil
        guard appState.pipelineHistory.contains(where: { $0.id == id }) else { return }
        clearSearchForOpenRequest()
        // After the cleared search settles, so its own focus handling
        // doesn't move the selection afterwards.
        DispatchQueue.main.async {
            selection.focus(id)
            scheduleRecoveryScrollRestore(for: id)
        }
    }

    /// A search that doesn't match the requested note would hide it.
    private func clearSearchForOpenRequest() {
        guard isSearchOpen || !searchText.isEmpty else { return }
        closeSearch()
        endSearchSession()
    }

    private func scheduleRecoveryScrollRestore(for itemID: UUID) {
        recoveryScrollRestoreRequest = RecoveryScrollRestoreRequest(itemID: itemID)
    }

    private func restoreRecoveryScrollPosition(
        request: RecoveryScrollRestoreRequest?,
        proxy: ScrollViewProxy
    ) {
        guard let request,
              filteredHistory.contains(where: { $0.id == request.itemID }) else {
            return
        }
        DispatchQueue.main.async {
            proxy.scrollTo(request.itemID, anchor: .center)
        }
    }

    private var transcriptionSelectionLabel: String {
        appState.transcriptionEnabled
            ? appState.noteBrowserTranscriptionChoiceLabel
            : localizedCatalogString("Off")
    }

    private var transcriptionSelectionDetailLabel: String {
        appState.transcriptionEnabled
            ? appState.noteBrowserTranscriptionChoiceDetailLabel
            : localizedCatalogString("Off")
    }

    private func transcriptionChoiceDisplays(in section: String) -> [TranscriptionChoiceDisplay] {
        appState.noteBrowserTranscriptionChoiceDisplays.filter { $0.section == section }
    }

    var body: some View {
        // Reads the window's title bar height before the panels run under it.
        GeometryReader { proxy in
            browserBody
                .onAppear {
                    titleBarExtraHeight = TitleBarLayout.extraHeight(titleBarHeight: proxy.safeAreaInsets.top)
                }
                .onChange(of: proxy.safeAreaInsets.top) { height in
                    titleBarExtraHeight = TitleBarLayout.extraHeight(titleBarHeight: height)
                }
        }
        // A GeometryReader has no minimum of its own, so the window's minimum
        // size is set here; inside it would not reach the window.
        .frame(minWidth: 800, minHeight: 520)
    }

    private var browserBody: some View {
        Group {
            if appState.isHistoryUnavailable {
                historyUnavailableView
            } else {
                HStack(spacing: 0) {
            sidebarPanel
            detailPanel
                // The note runs under the title bar too, its header just below
                // the traffic lights' row, and the space around it drags.
                .ignoresSafeArea(.container, edges: .top)
                .overlay(alignment: .top) {
                    WindowDragArea()
                        .frame(height: 16)
                }
                .onChange(of: appState.pendingSummaryDeletion?.id) { _ in
                    guard appState.pendingSummaryDeletion != nil else { return }
                    NSAccessibility.post(
                        element: NSApplication.shared,
                        notification: .announcementRequested,
                        userInfo: [
                            .announcement: localizedCatalogString("Summary deleted"),
                            .priority: NSAccessibilityPriorityLevel.medium.rawValue
                        ]
                    )
                }
        }
        .onAppear {
            let ids = Set(appState.pipelineHistory.map(\.id))
            knownHistoryIDs = ids
            seenHistoryIDs = ids.union(appState.recentlyDeletedNotes.map(\.id))
            hasLoadedHistory = true
            if selectedItemID == nil {
                selection.focus(appState.pipelineHistory.first?.id)
            }
            openRequestedNote()
        }
        // Audio dragged onto the window imports like the import button (#703).
        .overlay {
            if let audioDropTarget {
                AudioFileDropZone(target: audioDropTarget)
            }
        }
        .overlay {
            AudioFileDropTarget(
                isEnabled: acceptsAudioDrop,
                onTargetChange: { audioDropTarget = $0 },
                onDrop: { fileURL, promiseFolder, skippedCount in
                    beginAudioImport(fileURL, promiseFolder: promiseFolder)
                    audioDropSkippedNotice = skippedCount > 0
                        ? localizedCatalogString("Audio files import one at a time, starting with the first.")
                        : nil
                },
                onDropFailed: { failure in
                    switch failure {
                    case .notReceived:
                        showDeletionNotice(localizedCatalogString(
                            "Couldn’t get the dropped file. Try again, or drag it to Finder first."
                        ))
                    case .notImportable:
                        showDeletionNotice(localizedCatalogString(
                            "This file isn’t audio Quill can import."
                        ))
                    }
                }
            )
        }
        .task {
            // Drop folders an earlier run left behind, for example after a crash.
            await Task.detached(priority: .utility) {
                AudioFileDrop.removeStalePromiseFolders()
            }.value
        }
        .sheet(item: $pendingAudioImport, onDismiss: {
            guard let notice = audioDropSkippedNotice else { return }
            audioDropSkippedNotice = nil
            showDeletionNotice(notice)
        }) { importRequest in
            AudioImportSheet(
                request: importRequest,
                calendarModel: importRequest.calendarModel
            ) { choice in
                let calendarModel = importRequest.calendarModel
                let openWhenAsked = selectedItemID
                pendingAudioImport = nil
                appState.importAudioFile(
                    importRequest.fileURL,
                    choice: choice,
                    recordingTime: calendarModel.recordingTime,
                    // A load that timed out proceeds with no event rather
                    // than an event from the previously shown day.
                    calendarEvent: calendarModel.isLoading ? nil : calendarModel.selectedEvent,
                    calendarDay: calendarModel.day,
                    onNoteAdded: { noteID in
                        // The note has its own copy of the audio now.
                        importRequest.promiseFolder.map { AudioFileDrop.removePromiseFolder($0) }
                        openChosenNote(noteID, ifStillOpen: openWhenAsked)
                    }
                )
            } onOpenProviderSettings: {
                pendingAudioImport = nil
                importRequest.promiseFolder.map { AudioFileDrop.removePromiseFolder($0) }
                appState.openProviderSettings()
            } onCancel: {
                pendingAudioImport = nil
                importRequest.promiseFolder.map { AudioFileDrop.removePromiseFolder($0) }
            }
        }
        .confirmationDialog(
            deletionConfirmationTitle,
            isPresented: $showDeletionConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) { performPendingDeletion() }
            Button("Cancel", role: .cancel) { pendingDeletionIDs = [] }
        } message: {
            Text(localizedCatalogString(deletionConfirmation.messageKey))
        }
        .background(NoteBrowserKeyCommandMonitor(windowReference: browserWindow, handle: handleKeyCommand))
        // Notes that start a summary or a retry while checked leave the selection.
        .onChange(of: appState.meetingSummaryGeneratingNoteIDs) { _ in
            selection.retainSelectable(isBulkSelectable)
        }
        .onChange(of: appState.retryingItemIDs) { _ in
            selection.retainSelectable(isBulkSelectable)
        }
        .onChange(of: appState.recoveringRecordingIDs) { _ in
            selection.retainSelectable(isBulkSelectable)
        }
        #if QUILL_DESIGN_SHOTS
        // Design screenshots only (`DesignSceneFixture`).
        .onReceive(NotificationCenter.default.publisher(for: DesignSceneFixture.browserStateNotification)) { _ in
            applyDesignSceneBrowserState()
        }
        .onAppear { applyDesignSceneBrowserState() }
        #endif
        // Open Note in Settings › Recently Deleted asks for a restored note.
        .onChange(of: appState.noteBrowserOpenRequest) { _ in
            openRequestedNote()
        }
        // A recording the person started opens its note, even over the
        // open note (#549).
        .onChange(of: appState.ownRecordingNoteToOpen) { id in
            // A start while a note is being edited here is a dictation into
            // that note; switching would take its cursor. Dictation won't
            // create a note after #551.
            guard let id, isSearchFieldFocused || !browserWindow.isEditingText else { return }
            openChosenNote(id)
        }
        .onChange(of: searchText) { _ in
            if selection.showsSelectionUI {
                selection.retainVisible(filteredHistory.map(\.id))
                // A search that ends while selecting several notes ends its
                // session too, so the next search starts fresh.
                if !isSearchActive {
                    endSearchSession()
                }
            } else {
                keepOpenNoteInSearchResults()
            }
        }
        .onChange(of: selectedItemID) { newID in
            // Once the person opens a note, even one the search had opened,
            // it counts as their choice when the search is cleared.
            if newID != noteOpenedBySearch {
                noteOpenedBySearch = nil
            }
        }
        .onReceive(appState.$pipelineHistory) { newHistory in
            let ids = newHistory.map(\.id)
            let isRecoveryImport = appState.isHistoryRecoveryOperationInProgress
            // During a search, fall back to and auto-select only results.
            let visibleIDs = isSearchActive
                ? newHistory.filter(matchesSearch).map(\.id)
                : ids
            showArrivals(NoteArrivalAnimation.animatedArrivals(
                visibleIDs: visibleIDs,
                seenIDs: seenHistoryIDs,
                hasLoaded: hasLoadedHistory,
                isRecoveryImport: isRecoveryImport
            ))
            if hasLoadedHistory {
                seenHistoryIDs.formUnion(ids)
            }
            if selection.showsSelectionUI {
                // Keep a multi-selection; new notes don't take over while selecting.
                // This fires before the change lands, so filter the new value.
                selection.retainVisible(visibleIDs)
                selection.retainSelectable(bulkSelectableIDs(in: newHistory).contains)
                knownHistoryIDs = Set(ids)
                return
            }
            // Opening a note here goes through the search, so typing a query
            // keeps the search field focused and the search open (#436).
            switch NoteSelection.focusAfterHistoryChange(
                current: selectedItemID,
                historyIDs: ids,
                visibleIDs: visibleIDs,
                knownIDs: knownHistoryIDs,
                isRecoveryImport: isRecoveryImport
            ) {
            case .keep(let restoreScroll):
                if restoreScroll, let current = selectedItemID {
                    scheduleRecoveryScrollRestore(for: current)
                }
            case .open(let id, let restoreScroll):
                openNoteForSearch(id)
                if restoreScroll, let id {
                    scheduleRecoveryScrollRestore(for: id)
                }
            }
            knownHistoryIDs = Set(ids)
                }
            }
        }
    }

    private var historyUnavailableView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(QuillColor.statusProcessing)
            Text("Recording history couldn’t be opened")
                .font(.system(size: 20, weight: .semibold))
            Text("Your notes and audio files were not deleted. Restart Quill to try again, or open the data folder for support and recovery.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            HistoryUnavailableRecoveryActions()
                .controlSize(.large)
            Spacer()
        }
        .padding(32)
        .frame(minWidth: 800, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    // MARK: - Sidebar

    /// Fixed-width source control: icons for what the next recording
    /// captures (microphone, System Audio, or both). Clicking opens an AppKit
    /// NSMenu with the audio source and microphone choices, mirroring the menu
    /// bar Microphone submenu. While recording, selecting an input switches the
    /// active recording's input instead of only setting the next recording's.
    private var inputPickerMenu: some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                if appState.selectedAudioSource.requiresMicrophonePermission {
                    Image(systemName: "mic")
                }
                if appState.selectedAudioSource == .microphoneAndSystemAudio {
                    Text(verbatim: "+")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                if appState.selectedAudioSource != .microphone {
                    // "This Mac": sound playing on the computer.
                    Image(systemName: "macbook")
                }
            }
            .font(.system(size: 11, weight: .medium))
            .frame(maxWidth: .infinity)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, QuillSpacing.space8)
        .frame(width: 66, height: 26)
        .background(
            Color.primary.opacity(QuillContrast.fillOpacity(0.06, increased: increasesContrast)),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .contentShape(Rectangle())
        // The overlay below is the control VoiceOver reads.
        .accessibilityHidden(true)
        .overlay {
            InputMenuCatcher(configuration: AudioInputMenuConfiguration(
                sources: AudioRecordingSource.allCases.map {
                    AudioInputMenuOption(
                        id: $0.id,
                        name: $0.titleKey,
                        isStaticQuillName: true
                    )
                },
                disabledSourceIDs: Set(
                    AudioRecordingSource.allCases
                        .filter { !appState.isAudioSourceSelectable($0) }
                        .map(\.id)
                ),
                microphones: [
                    AudioInputMenuOption(
                        id: AudioInputDevice.defaultMicrophoneID,
                        name: appState.systemDefaultMicrophoneDisplayName(),
                        isStaticQuillName: false
                    )
                ] + appState.availableMicrophones.map {
                    AudioInputMenuOption(
                        id: $0.uid,
                        name: $0.name,
                        isStaticQuillName: false
                    )
                },
                selectedSourceID: appState.selectedAudioSourceID,
                selectedMicrophoneID: appState.selectedMicrophoneDeviceID,
                microphoneSelectionEnabled: !appState.isRecording,
                accessibilityLabel: localizedCatalogString("Audio Source"),
                accessibilityValue: audioInputSummary,
                onSelectSource: appState.selectAudioSource(withID:),
                onSelectMicrophone: appState.selectMicrophoneDevice
            ))
        }
        .help(Text(verbatim: audioInputSummary))
        .overrideCursor(.arrow)
    }

    /// The microphone name and source, such as "MacBook Pro Microphone +
    /// System Audio", for the source control's tooltip.
    private var audioInputSummary: String {
        let microphoneName: String
        if appState.selectedMicrophoneDeviceID == AudioInputDevice.defaultMicrophoneID {
            microphoneName = appState.systemDefaultMicrophoneDisplayName()
        } else {
            microphoneName = appState.availableMicrophones
                .first(where: { $0.uid == appState.selectedMicrophoneDeviceID })?
                .name ?? appState.systemDefaultMicrophoneDisplayName()
        }
        switch appState.selectedAudioSource {
        case .microphone:
            return microphoneName
        case .systemAudio:
            return localizedCatalogString("System Audio")
        case .microphoneAndSystemAudio:
            return localizedCatalogFormat("%@ + System Audio", microphoneName)
        }
    }

    /// The transcription model control. It fills the space beside the source
    /// control, so its size never changes with the selected model. Like the
    /// source control, the whole pill opens the menu, not only its label.
    private var transcriptionModelMenu: some View {
        let isEnabled = !appState.isRecording && !appState.isTranscribing
        return HStack(spacing: 6) {
            Image(systemName: "waveform")
            Text(transcriptionSelectionLabel)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(
            Color.primary.opacity(QuillContrast.fillOpacity(0.06, increased: increasesContrast)),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        // The overlay below is the control VoiceOver reads.
        .accessibilityHidden(true)
        .overlay {
            TranscriptionMenuCatcher(configuration: TranscriptionMenuConfiguration(
                off: TranscriptionMenuOption(
                    id: Self.transcriptionOffMenuID,
                    title: localizedCatalogString("Off"),
                    isSelected: !appState.transcriptionEnabled,
                    isEnabled: true
                ),
                sections: ["Cloud", "On This Mac"].map { section in
                    TranscriptionMenuSection(
                        title: localizedCatalogString(section),
                        options: transcriptionChoiceDisplays(in: section)
                            .map(transcriptionMenuOption)
                    )
                },
                isEnabled: isEnabled,
                accessibilityLabel: localizedCatalogString("Transcription Method"),
                accessibilityValue: transcriptionSelectionDetailLabel,
                onSelect: selectTranscriptionMenuOption
            ))
        }
        .help(Text(verbatim: transcriptionSelectionDetailLabel))
        .overrideCursor(.arrow)
    }

    private static let transcriptionOffMenuID = "transcription-off"

    private func transcriptionMenuOption(
        _ display: TranscriptionChoiceDisplay
    ) -> TranscriptionMenuOption {
        TranscriptionMenuOption(
            id: display.choice.id,
            title: display.localizedCompactLabel(),
            isSelected: appState.transcriptionEnabled
                && appState.currentNoteBrowserTranscriptionChoice == display.choice,
            isEnabled: appState.isNoteBrowserTranscriptionChoiceReady(display.choice)
        )
    }

    private func selectTranscriptionMenuOption(_ id: String) {
        if id == Self.transcriptionOffMenuID {
            appState.setNoteBrowserTranscriptionSelection(nil)
        } else if let display = appState.noteBrowserTranscriptionChoiceDisplays
            .first(where: { $0.choice.id == id }) {
            appState.setNoteBrowserTranscriptionSelection(display.choice)
        }
    }

    /// "3 selected", shown beside Select All in selection mode.
    private var selectedCountText: String {
        localizedCatalogFormat("%lld selected", selection.selectedIDs.count)
    }

    private func headerIconButton(
        _ systemImage: String,
        help: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 24)
                .modifier(DimmedWhenDisabled())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(help))
        .overrideCursor(.arrow)
    }

    /// The first row shares the title bar with the traffic lights: search,
    /// import, and Select on the right. Empty space in it drags the window.
    private var sidebarTitleRow: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 6)
            headerIconButton("magnifyingglass", help: "Search Notes") {
                toggleSearch()
            }
            .foregroundStyle(searchText.isEmpty ? Color.secondary : Color.accentColor)
            .background {
                // ⌘F opens or focuses search and keeps the query; only the
                // magnifier itself closes an open search.
                Button("") { openSearch() }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // Search and import stay in place but pause while selecting.
            .disabled(selection.showsSelectionUI)
            headerIconButton("waveform.badge.plus", help: "Import Audio File") {
                showAudioImportPicker()
            }
            .foregroundStyle(.secondary)
            .disabled(appState.isRecording || selection.showsSelectionUI)
            // One button in one place: Select, then Done in selection mode,
            // or Cancel once a note is selected (#779). Both only leave
            // selection mode. The capsule keeps the wider title's width so
            // the icons beside it don't move when the title changes.
            if selection.showsSelectionUI {
                let exitTitle = localizedCatalogString(selection.exitAction.titleKey)
                Button { selection.endSelectionMode() } label: {
                    ZStack {
                        ForEach(NoteSelectionExitAction.allCases, id: \.self) { action in
                            Text(verbatim: localizedCatalogString(action.titleKey)).hidden()
                        }
                        Text(verbatim: exitTitle)
                    }
                }
                    .accessibilityLabel(Text(verbatim: exitTitle))
                    .buttonStyle(SidebarCapsuleButtonStyle())
                    .overrideCursor(.arrow)
            } else {
                Button("Select") { beginSelection() }
                    .buttonStyle(SidebarCapsuleButtonStyle())
                    .help("Select multiple notes")
                    .disabled(appState.pipelineHistory.isEmpty)
                    .overrideCursor(.arrow)
            }
        }
        .padding(.leading, 90)
        .padding(.trailing, 10)
        // The designed title bar height; the traffic lights are centered on
        // this row even where the bar is taller.
        .frame(height: TitleBarLayout.designedHeight)
        .background(WindowDragArea())
    }

    /// Everything above the note list. It sits in the list's top safe area,
    /// so notes scroll beneath it once the list is scrolled.
    private var sidebarHeader: some View {
        VStack(spacing: 0) {
            sidebarTitleRow
            // Keeps the row below out of a title bar taller than designed.
            Color.clear
                .frame(height: titleBarExtraHeight)
                .background(WindowDragArea())
            // Selection mode and search swap the source and model row for the
            // selected count and Select All, or the search field, so the
            // header keeps its height.
            HStack(spacing: 6) {
                if isSearchOpen && !selection.showsSelectionUI {
                    searchField
                } else if selection.showsSelectionUI {
                    Text(verbatim: selectedCountText)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .padding(.leading, 2)
                    Spacer()
                    // One value for the title and the tap, so the tap does what the button says.
                    let selectAllAction = selectAllAction
                    Button(localizedCatalogString(selectAllAction.titleKey)) {
                        switch selectAllAction {
                        case .selectAll: _ = selectAllVisibleNotes()
                        case .deselectAll: selection.deselectAll()
                        }
                    }
                        .buttonStyle(SidebarCapsuleButtonStyle())
                        .overrideCursor(.arrow)
                } else {
                    inputPickerMenu
                    transcriptionModelMenu
                }
            }
            .frame(height: 26)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        // Always translucent, so notes never show through unblurred even when
        // a fast scroll outruns the scroll-offset update. Only the hairline
        // follows the scroll position. Opaque under Reduce Transparency.
        .background(QuillTransparency.background(.ultraThinMaterial, reduceTransparency: reduceTransparency))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(QuillContrast.fillOpacity(0.1, increased: increasesContrast)))
                .frame(height: 0.5)
                .opacity(isNoteListScrolled ? 1 : 0)
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { sidebarHeaderHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { sidebarHeaderHeight = $0 }
            }
        )
    }

    /// True once the first note has scrolled under the header.
    private var isNoteListScrolled: Bool {
        !filteredHistory.isEmpty && noteListTopOffset < sidebarHeaderHeight + 5
    }

    private func toggleSearch() {
        if isSearchOpen && isSearchFieldFocused {
            closeSearch()
        } else {
            openSearch()
        }
    }

    private func openSearch() {
        guard !selection.showsSelectionUI else { return }
        isSearchOpen = true
        DispatchQueue.main.async { isSearchFieldFocused = true }
    }

    private func closeSearch() {
        searchText = ""
        isSearchFieldFocused = false
        isSearchOpen = false
    }

    private var floatingRecordButton: some View {
        Button {
            let openWhenAsked = selectedItemID
            appState.toggleRecordingFromNoteBrowser { openChosenNote($0, ifStillOpen: openWhenAsked) }
        } label: {
            ZStack {
                Circle()
                    .fill(appState.isRecording ? QuillColor.statusProcessing : QuillColor.statusRecording)
                if appState.isRecording {
                    RoundedRectangle(cornerRadius: QuillRadius.radius3)
                        .fill(.white)
                        .frame(width: 14, height: 14)
                }
            }
            .frame(width: QuillControlSize.recordButton, height: QuillControlSize.recordButton)
            .overlay(Circle().strokeBorder(QuillColor.recordRing.color(for: colorScheme), lineWidth: 1))
            .quillShadow(.record)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(appState.isRecording ? "Stop recording" : "Start recording")
        .accessibilityLabel(appState.isRecording ? "Stop recording" : "Start recording")
        .padding(.bottom, QuillSpacing.space16)
        .overrideCursor(.arrow)
    }

    /// The capsule's measured height, so a wrapped notice never covers the
    /// list's last rows.
    @State private var deletionCapsuleHeight: CGFloat = 36

    private var isShowingDeletionCapsule: Bool {
        appState.pendingSummaryDeletion != nil
            || deletionNotice != nil
    }

    @ViewBuilder
    private var deletionCapsule: some View {
        Group {
            if let pending = appState.pendingSummaryDeletion {
                NoteDeletionCapsule(
                    message: localizedCatalogString("Summary deleted"),
                    cancel: { appState.cancelPendingSummaryDeletion() },
                    countdown: (
                        startedUptime: pending.startedUptime,
                        duration: AppState.summaryDeletionCancelWindow
                    )
                )
                // A new deletion restarts the countdown.
                .id(pending.id)
            } else if let deletionNotice {
                NoteDeletionCapsule(message: deletionNotice)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { deletionCapsuleHeight = max(36, proxy.size.height) }
                    .onChange(of: proxy.size.height) { deletionCapsuleHeight = max(36, $0) }
            }
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .animation(QuillCurve.reveal.animation, value: appState.pendingSummaryDeletion?.id)
    }

    private var sidebarPanel: some View {
        ZStack(alignment: .bottom) {
            // The header overlays the list, and the list reserves the header's
            // height at its top, so notes scroll beneath the header.
            noteList
                .overlay(alignment: .top) { sidebarHeader }
            if !selection.showsSelectionUI {
                floatingRecordButton
            }
            // Deletion notices sit with the list the notes left, above the
            // Record button, not over the note that opens next (#440).
            deletionCapsule
                .padding(.horizontal, 12)
                .padding(.bottom, selection.showsSelectionUI ? 16 : 72)
        }
        .frame(width: QuillNoteLayout.listColumnWidth)
        .background(QuillTransparency.background(.ultraThinMaterial, reduceTransparency: reduceTransparency))
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(QuillContrast.fillOpacity(0.07, increased: increasesContrast)))
                .frame(width: 0.5)
        }
        // The sidebar runs under the transparent title bar, so its first row
        // shares the title bar with the traffic lights.
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder
    private var noteList: some View {
        // One container, so the header overlaid on it (and its search field)
        // keeps its identity when the list switches to "No Search Results".
        ZStack(alignment: .top) {
            if appState.pipelineHistory.isEmpty {
                emptyListState
                    .padding(.top, sidebarHeaderHeight)
            } else if filteredHistory.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 22, weight: .ultraLight))
                        .foregroundStyle(.tertiary)
                    Text(verbatim: localizedCatalogString(NoteEmptyStateCopy.noSearchResults))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                // Fill the sidebar: the header overlays this view at its
                // width, so a narrow view squeezed the search field away.
                .frame(maxWidth: .infinity)
                .padding(.top, sidebarHeaderHeight)
            } else {
                // One check per render, not one lookup per row.
                let isSelectable = isBulkSelectable
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredHistory) { item in
                                let isJustArrived = highlightedArrivals[item.id] != nil
                                NoteListRow(
                                    displayData: NoteListRowDisplayData(
                                        item: item,
                                        retryingIDs: appState.retryingItemIDs,
                                        stoppedCloudIDs: appState.stoppedCloudTranscriptionIDs,
                                        postProcessingIDs: appState.postProcessingNoteIDs,
                                        cloudProgress: appState.cloudTranscriptionProgressByHistoryID[item.id]
                                    ),
                                    isSelected: selection.showsSelectionUI
                                        ? selection.selectedIDs.contains(item.id)
                                        : selectedItemID == item.id,
                                    isKeyboardHighlighted: isNoteListFocused
                                        && !selection.showsSelectionUI
                                        && selectedItemID == item.id,
                                    selectionMark: selectionMark(for: item.id, isSelectable: isSelectable),
                                    isJustArrived: isJustArrived,
                                    noteWorkBoard: appState.noteWorkBoard
                                )
                                .id(item.id)
                                .onTapGesture { handleRowClick(item.id) }
                                .accessibilityAction { handleRowClick(item.id) }
                                .accessibilityAction(named: Text("Select")) {
                                    beginSelection(including: item.id)
                                }
                                .accessibilityAction(named: Text("Delete…")) {
                                    requestDeletion(of: item.id)
                                }
                                .contextMenu {
                                    Button("Select") { beginSelection(including: item.id) }
                                    Divider()
                                    Button("Delete…", role: .destructive) {
                                        requestDeletion(of: item.id)
                                    }
                                    // Wait for Recover Again, or for the recording, to finish.
                                    .disabled(
                                        appState.recoveringRecordingIDs.contains(item.id)
                                            || appState.isRecordingInProgress(noteID: item.id)
                                    )
                                }
                                // Last, so it reaches the ForEach element. Only a
                                // row that just arrived moves in; other list
                                // changes keep appearing as before.
                                .transition(isJustArrived ? noteArrivalTransition : .identity)
                            }
                        }
                        // With Reduce Motion nothing moves: the row appears with its tint.
                        .animation(reduceMotion ? nil : QuillCurve.arrival.animation, value: arrivalAnimationToken)
                        .padding(.horizontal, 8)
                        // Tracks where the list's top sits relative to the
                        // header. Measured on the whole stack, which stays
                        // alive however far the list scrolls.
                        .background(
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: NoteListTopOffsetKey.self,
                                    value: geometry.frame(in: .named("noteList")).minY
                                )
                            }
                        )
                        .padding(.top, sidebarHeaderHeight + 6)
                        // Room for the floating Record button, and for the
                        // deletion capsule while it shows.
                        .padding(.bottom, (selection.showsSelectionUI ? 6 : 72)
                            + (isShowingDeletionCapsule ? deletionCapsuleHeight + 10 : 0))
                    }
                    .coordinateSpace(name: "noteList")
                    // Tab reaches the list; ↑/↓ then move the open note.
                    .focusable()
                    .focused($isNoteListFocused)
                    .modifier(NoFocusRing())
                    .onMoveCommand { direction in
                        moveListFocus(direction, proxy: proxy)
                    }
                    .accessibilityLabel(Text("Notes"))
                    .onPreferenceChange(NoteListTopOffsetKey.self) { noteListTopOffset = $0 }
                    .onAppear {
                        restoreRecoveryScrollPosition(
                            request: recoveryScrollRestoreRequest,
                            proxy: proxy
                        )
                    }
                    .onChange(of: recoveryScrollRestoreRequest?.id) { _ in
                        restoreRecoveryScrollPosition(
                            request: recoveryScrollRestoreRequest,
                            proxy: proxy
                        )
                    }
                }
            }
        }
    }

    /// Opened by the magnifier or ⌘F. With an empty query it closes when focus
    /// leaves; Esc or the clear button clears the query and closes it.
    private var searchField: some View {
        HStack(spacing: QuillSpacing.space6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)
            TextField("Search Notes", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFieldFocused)
                .onExitCommand { closeSearch() }
            if !searchText.isEmpty {
                Button { closeSearch() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear Search")
            }
        }
        .padding(.horizontal, QuillSpacing.space9)
        .frame(height: QuillControlSize.searchField)
        .background(
            QuillColor.fillChip.color(for: colorScheme),
            in: RoundedRectangle(cornerRadius: QuillRadius.radius7)
        )
        .onChange(of: isSearchFieldFocused) { isFocused in
            // Focus lost to a note the search just opened doesn't close it.
            if !isFocused && searchText.isEmpty && !isMovingOpenNoteForSearch {
                isSearchOpen = false
            }
        }
    }

    private func selectionMark(for id: UUID, isSelectable: (UUID) -> Bool) -> NoteListRow.SelectionMark? {
        guard selection.showsSelectionUI else { return nil }
        if selection.selectedIDs.contains(id) { return .selected }
        return isSelectable(id) ? .unselected : .unavailable
    }

    private func showAudioImportPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = Array(AudioImportOptions.broadlySupportedExtensions)
            .sorted()
            .compactMap { UTType(filenameExtension: $0) }
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose an audio file. Supported formats: FLAC, MP3, MP4, MPEG, MPGA, M4A, OGG, WAV, WEBM")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            beginAudioImport(url)
        }
    }

    /// Like the import button: not while recording, selecting, or importing.
    private var acceptsAudioDrop: Bool {
        !appState.isHistoryUnavailable
            && !appState.isRecording
            && !selection.showsSelectionUI
            && pendingAudioImport == nil
    }

    /// Opens the import sheet for a file chosen in the panel or dropped on the window.
    private func beginAudioImport(_ url: URL, promiseFolder: URL? = nil) {
        let calendarModel = AudioImportCalendarModel()
        calendarModel.start(fileURL: url, appState: appState)
        pendingAudioImport = PendingAudioImport(
            fileURL: url,
            currentChoice: appState.currentNoteBrowserTranscriptionChoice,
            apiStandardModelID: appState.transcriptionModel,
            apiStandardModelIDs: appState.standardAPIModelIDs,
            hasAPIKey: appState.hasTranscriptionAPIKey,
            hasNativeLocalWhisperModel: appState.hasNativeLocalWhisperModel,
            legacyLocalWhisperModels: appState.installedLegacyLocalWhisperModels,
            localAIModels: appState.audioImportLocalAIModels,
            calendarModel: calendarModel,
            promiseFolder: promiseFolder
        )
    }

    /// One quiet line; the detail pane carries the full empty state.
    private var emptyListState: some View {
        VStack {
            Text(verbatim: localizedCatalogString(NoteEmptyStateCopy.noRecordingsListLine))
                .quillTextStyle(.emptyDetail)
                .foregroundStyle(.secondary)
                .padding(.top, QuillSpacing.space24)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, QuillSpacing.space20)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detailPanel: some View {
        if selection.showsSelectionUI {
            NoteMultiSelectionPanel(count: selection.selectedIDs.count) {
                requestDeletion()
            }
        } else if let id = selectedItemID,
           let item = appState.pipelineHistory.first(where: { $0.id == id }) {
            NoteDetailView(
                item: item,
                isSearchActive: isSearchActive,
                prefersSummaryTab: searchMatcher.matchesOnlyInSummary(item, query: searchText),
                titleBarExtraHeight: titleBarExtraHeight,
                noteWorkBoard: appState.noteWorkBoard,
                speakerLabels: appState.speakerLabels
            ) {
                deleteConfirmedNote(id)
            }
            .id(id)
        } else if appState.pipelineHistory.isEmpty {
            emptyDetailNoRecordings
        } else if isSearchActive, filteredHistory.isEmpty {
            emptyDetailNoSearchResults
        } else {
            emptyDetailNoSelection
        }
    }

    private var emptyDetailNoSearchResults: some View {
        VStack {
            Spacer()
            NoteEmptyState(
                systemImage: "magnifyingglass",
                title: localizedCatalogString(NoteEmptyStateCopy.noMatchingNotes),
                detail: localizedCatalogFormat(
                    NoteEmptyStateCopy.noMatchingNotesDetailFormat,
                    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                ),
                style: .standard,
                edge: .solid
            )
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var emptyDetailNoSelection: some View {
        VStack {
            Spacer()
            NoteEmptyState(
                systemImage: "doc.text",
                title: localizedCatalogString(NoteEmptyStateCopy.selectNoteTitle),
                detail: localizedCatalogString(NoteEmptyStateCopy.selectNoteDetail),
                style: .standard,
                edge: .solid
            )
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var emptyDetailNoRecordings: some View {
        VStack {
            Spacer()
            NoteEmptyState(
                systemImage: "mic",
                title: localizedCatalogString(NoteEmptyStateCopy.noRecordingsTitle),
                detail: localizedCatalogString(NoteEmptyStateCopy.noRecordingsDetail(mentionsShortcut: true)),
                style: .hero,
                edge: .dashed
            )
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }
}

// MARK: - Horizontally Scrollable Title Field

private struct HorizontallyScrollableTitleField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> TitleHorizontalScrollView {
        let scrollView = TitleHorizontalScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        // The note runs under the transparent title bar; without this the
        // scroll view insets its text by the title bar height and clips it.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .automatic

        let textView = TitleSingleLineTextView()
        textView.delegate = context.coordinator
        textView.placeholder = placeholder
        textView.setAccessibilityLabel(localizedCatalogString("Note Title"))
        textView.setAccessibilityPlaceholderValue(placeholder)
        textView.string = text
        textView.font = QuillTypeStyle.noteTitle.nsFont
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.maximumNumberOfLines = 1
        textView.textContainer?.lineBreakMode = .byClipping
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 38)
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = false
        textView.minSize = NSSize(width: 0, height: 38)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 38)
        textView.updateDocumentWidth(minimumWidth: 0)

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: TitleHorizontalScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? TitleSingleLineTextView else { return }
        textView.placeholder = placeholder
        textView.font = QuillTypeStyle.noteTitle.nsFont
        textView.textColor = .labelColor
        // Never during composition, such as a Korean syllable in progress.
        if textView.string != text, !textView.hasMarkedText() {
            let selectedRanges = textView.selectedRanges
            textView.string = text
            let stringLength = (textView.string as NSString).length
            let clampedRanges = selectedRanges.map { value -> NSValue in
                let range = value.rangeValue
                let location = min(range.location, stringLength)
                let length = min(range.length, stringLength - location)
                return NSValue(range: NSRange(location: location, length: length))
            }
            textView.selectedRanges = clampedRanges
            // Undo steps from typing point into the old title.
            textView.undoManager?.removeAllActions()
            textView.updateDocumentWidth(minimumWidth: scrollView.contentView.bounds.width)
            // A new title (another note, a sync) shows its first words.
            scrollView.restAtTitleStart()
        } else {
            textView.updateDocumentWidth(minimumWidth: scrollView.contentView.bounds.width)
        }
        textView.needsDisplay = true
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: HorizontallyScrollableTitleField

        init(_ parent: HorizontallyScrollableTitleField) {
            self.parent = parent
        }

        /// The title keeps its own undo history, apart from the transcript's.
        private let titleUndoManager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? {
            titleUndoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? TitleSingleLineTextView else { return }
            textView.updateDocumentWidth(minimumWidth: textView.enclosingScrollView?.contentView.bounds.width ?? 0)
            parent.text = textView.string
        }

        /// Editing ended: the title shows its first words again (#866).
        func textDidEndEditing(_ notification: Notification) {
            guard let textView = notification.object as? TitleSingleLineTextView else { return }
            (textView.enclosingScrollView as? TitleHorizontalScrollView)?.restAtTitleStart(evenWhileEditing: true)
        }
    }
}

private final class TitleHorizontalScrollView: NSScrollView {
    /// The person scrolled the title sideways since it last rested at its
    /// start, so a width change keeps their place (#866, like the iPhone).
    private var scrolledSinceRest = false

    private var maximumScrollX: CGFloat {
        max(0, (documentView?.bounds.width ?? 0) - contentView.bounds.width)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        (documentView as? TitleSingleLineTextView)?.updateDocumentWidth(minimumWidth: contentView.bounds.width)
        if !scrolledSinceRest { restAtTitleStart() }
    }

    /// Shows the title's first words: the left end, or the right end of a
    /// right-to-left title wider than the field, which would otherwise open
    /// on the end of its sentence (#866). Not while the title is being
    /// typed, where the caret leads.
    func restAtTitleStart(evenWhileEditing: Bool = false) {
        guard let textView = documentView as? TitleSingleLineTextView else { return }
        // A new title or an ended edit forgets an earlier scroll, so a later
        // resize rests the title even if typing is still going on now.
        scrolledSinceRest = false
        guard evenWhileEditing || window?.firstResponder !== textView else { return }
        let x = NoteTitleText.restingScrollOffset(
            title: textView.string,
            textWidth: Double(textView.measuredTextWidth),
            visibleWidth: Double(contentView.bounds.width)
        )
        contentView.scroll(to: NSPoint(x: CGFloat(x), y: 0))
        reflectScrolledClipView(contentView)
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > 0.01 {
            let before = contentView.bounds.origin.x
            super.scrollWheel(with: event)
            // Only a swipe that moved the title counts as scrolling it.
            if contentView.bounds.origin.x != before { scrolledSinceRest = true }
            return
        }

        guard abs(event.scrollingDeltaY) > 0.1 else {
            super.scrollWheel(with: event)
            return
        }

        let delta = -normalizedScrollDelta(event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
        guard canScrollHorizontally(by: delta) else {
            super.scrollWheel(with: event)
            return
        }

        scrollHorizontally(by: delta)
    }

    private func canScrollHorizontally(by delta: CGFloat) -> Bool {
        let maximumX = maximumScrollX
        guard maximumX > 0 else { return false }
        let currentX = contentView.bounds.origin.x
        return delta > 0 ? currentX < maximumX : currentX > 0
    }

    func clampHorizontalScrollOffset() {
        let maximumX = maximumScrollX
        let nextX = min(max(contentView.bounds.origin.x, 0), maximumX)
        contentView.scroll(to: NSPoint(x: nextX, y: 0))
        reflectScrolledClipView(contentView)
    }

    private func scrollHorizontally(by delta: CGFloat) {
        let maximumX = maximumScrollX
        let nextX = min(max(contentView.bounds.origin.x + delta, 0), maximumX)
        if nextX != contentView.bounds.origin.x { scrolledSinceRest = true }
        contentView.scroll(to: NSPoint(x: nextX, y: 0))
        reflectScrolledClipView(contentView)
    }

    private func normalizedScrollDelta(_ delta: CGFloat, precise: Bool) -> CGFloat {
        precise ? delta : delta * 38
    }
}

/// A text view that keeps its I-beam cursor except where a view on top of it
/// (the floating note toolbar) asks for its own cursor.
class CursorDeferringTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocusChange?(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocusChange?(false) }
        return resigned
    }

    override func mouseMoved(with event: NSEvent) {
        if let cursor = QuillCursorOverride.cursor(atWindowPoint: event.locationInWindow, in: window) {
            // Skip the text view's I-beam, but still pass the move up the
            // responder chain so the views above it, such as the toolbar's
            // hosting view and its help tags, see it.
            nextResponder?.mouseMoved(with: event)
            cursor.set()
            return
        }
        super.mouseMoved(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let cursor = QuillCursorOverride.cursor(atWindowPoint: event.locationInWindow, in: window) {
            cursor.set()
            return
        }
        super.cursorUpdate(with: event)
    }
}

private final class TitleSingleLineTextView: NSTextView {
    var placeholder: String = ""
    /// The title's (or placeholder's) own width, without the room left for
    /// the caret after it. A right-to-left title rests with its first words
    /// at the field's right edge (#866).
    private(set) var measuredTextWidth: CGFloat = 0

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 38)
    }

    override func insertNewline(_ sender: Any?) {
        window?.makeFirstResponder(nil)
    }

    // A one-line field: Tab and Shift-Tab move focus like a text field
    // instead of typing a tab into the title.
    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(sender)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        if let string = insertString as? String {
            super.insertText(Self.singleLine(string), replacementRange: replacementRange)
        } else if let attributedString = insertString as? NSAttributedString {
            super.insertText(NSAttributedString(string: Self.singleLine(attributedString.string)), replacementRange: replacementRange)
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? QuillTypeStyle.noteTitle.nsFont,
            .foregroundColor: NSColor.placeholderTextColor
        ]
        placeholder.draw(at: .zero, withAttributes: attributes)
    }

    func updateDocumentWidth(minimumWidth: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? QuillTypeStyle.noteTitle.nsFont
        ]
        let measuredText = string.isEmpty ? placeholder : string
        measuredTextWidth = ceil((measuredText as NSString).size(withAttributes: attributes).width)
        let measuredWidth = measuredTextWidth + 8
        let width = max(minimumWidth, measuredWidth)
        setFrameSize(NSSize(width: width, height: 38))
        textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 38)
        (enclosingScrollView as? TitleHorizontalScrollView)?.clampHorizontalScrollOffset()
    }

    private static func singleLine(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

// MARK: - Note List Row

private struct NoteListRow: View {
    enum SelectionMark {
        case selected, unselected
        /// Still recording or processing, so it can't join a multi-selection.
        case unavailable
    }

    let displayData: NoteListRowDisplayData
    let isSelected: Bool
    /// The open row while the list has keyboard focus.
    var isKeyboardHighlighted: Bool = false
    var selectionMark: SelectionMark? = nil
    /// Tinted for a moment after the note arrives (#542).
    var isJustArrived: Bool = false
    /// Where the note's running work has got, for the progress ring (#736
    /// step 9 decision 1).
    @ObservedObject var noteWorkBoard: NoteWorkBoard

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @State private var isHovered = false

    private var increasesContrast: Bool { colorSchemeContrast == .increased }

    var body: some View {
        // Centered: the checkbox sits in the middle of the template's height.
        HStack(alignment: .center, spacing: NoteListRowLayout.checkboxSpacing) {
            if let selectionMark {
                NoteSelectionCheckbox(mark: selectionMark)
            }
            // The text is QuillNoteUI's, drawn over the height template
            // (#736 step 9; 83 pt here, `size-note-row`).
            NoteListRowContent(
                metadata: displayData.rowDate,
                title: displayData.displayTitle,
                preview: displayData.preview,
                fonts: .mac,
                colors: NoteListRowColors(
                    meta: selectedMetaColor,
                    title: selectedTitleColor,
                    preview: selectedPreviewColor
                )
            ) {
                if displayData.rowState.showsAudioOnlyBadge {
                    NoteRowBadge(localizedCatalogString("Audio only"), foreground: selectedMetaColor)
                }
                if displayData.hasMeetingSummary {
                    NoteRowBadge(localizedCatalogString("Summary"), foreground: selectedMetaColor)
                }
            } status: {
                statusIndicator
            }
        }
        .padding(.horizontal, NoteListRowLayout.horizontalPadding)
        .padding(.vertical, NoteListRowLayout.verticalPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .noteListRowCard(
            isSelected: isSelected,
            isKeyboardHighlighted: isKeyboardHighlighted,
            isHovered: isHovered,
            // Only on a plain row, so it never reads as a selection state.
            showsArrivalTint: isJustArrived && !isSelected && selectionMark == nil
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        // One element for VoiceOver, with the state in words.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: NoteListRowAccessibility.label(
            title: displayData.displayTitle,
            date: displayData.isNamedByDate ? nil : displayData.rowDate,
            status: displayData.status,
            hasSummary: displayData.hasMeetingSummary,
            selection: selectionMark.map { mark in
                switch mark {
                case .selected: return .checked
                case .unselected: return .unchecked
                case .unavailable: return .unavailable
                }
            },
            isUnrecoveredRecording: displayData.isUnrecoveredRecording,
            workStageKey: displayData.workStageKey
        )))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// Row date and badges; stronger under Increase Contrast.
    private var selectedMetaColor: Color {
        if isKeyboardHighlighted { return Color.white.opacity(metaOpacity(0.85)) }
        return isSelected
            ? selectedTint(QuillColor.textRowSelectedMeta, strengthened: true)
            : Color.secondary.opacity(metaOpacity(0.7))
    }

    /// A selected row's text color for this appearance; the meta line also
    /// strengthens under Increase Contrast.
    private func selectedTint(_ token: QuillColor.SchemeTint, strengthened: Bool) -> Color {
        let tint = token.tint(for: colorScheme)
        guard strengthened else { return tint.color }
        return tint.withOpacity(metaOpacity(tint.opacity)).color
    }

    private func metaOpacity(_ normal: Double) -> Double {
        QuillContrast.opacity(normal, increased: increasesContrast)
    }

    private var selectedTitleColor: Color {
        if isKeyboardHighlighted { return .white }
        return isSelected
            ? selectedTint(QuillColor.textRowSelectedTitle, strengthened: false)
            : .primary
    }

    private var selectedPreviewColor: Color {
        if isKeyboardHighlighted { return Color.white.opacity(0.85) }
        return isSelected
            ? selectedTint(QuillColor.textRowSelectedPreview, strengthened: false)
            : .secondary
    }

    private var toolbarStrokeColor: Color {
        QuillColor.strokeGlass.color(for: colorScheme)
    }

    @ViewBuilder
    private var statusIndicator: some View {
        statusIndicatorContent
            // On the accent-colored row, a thin white ring keeps a dot of the
            // same color as the accent visible.
            .overlay {
                if isKeyboardHighlighted,
                   [.done, .failure].contains(displayData.rowState.dotRole),
                   !(differentiateWithoutColor && displayData.rowState.dotRole == .failure) {
                    Circle()
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1)
                        .frame(width: 8, height: 8)
                }
            }
    }

    @ViewBuilder
    private var statusIndicatorContent: some View {
        // Which dot each state draws is shared with the iPhone app
        // (`NoteListRowState.dotRole`); a finished and an audio-only note
        // both get the green dot.
        switch displayData.rowState.dotRole {
        case .done:
            Circle()
                .fill(QuillColor.statusDone)
                .frame(width: QuillControlSize.statusDot, height: QuillControlSize.statusDot)
        case .recording:
            // A red dot and the running time; the stage text is in the detail.
            HStack(spacing: QuillSpacing.space4) {
                Circle()
                    .fill(QuillColor.statusRecording)
                    .frame(width: QuillControlSize.statusDot, height: QuillControlSize.statusDot)
                if let startedAt = displayData.recordingStartedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(verbatim: RecordingElapsedFormat.string(from: startedAt, to: context.date))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(QuillColor.statusRecording.opacity(metaOpacity(0.8)))
                    }
                }
            }
        case .processing:
            // White on the keyboard-highlighted row's accent fill, like the
            // failed note's icon: the darker light-mode orange is hard to see
            // on blue.
            // A ring while the progress is known, otherwise the arc (#736
            // step 9 decision 1).
            NoteRowWorkIndicator(
                fraction: noteWorkBoard.work(for: displayData.id.uuidString).status?.progress?.fraction,
                color: isKeyboardHighlighted ? Color.white : QuillColor.statusProcessing
            )
        case .recovered:
            Image(systemName: "arrow.clockwise.circle")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(QuillColor.statusProcessing.opacity(metaOpacity(0.7)))
        case .failure:
            if differentiateWithoutColor {
                // Differentiate Without Color: a failed note gets a shape,
                // not only a red dot that matches a finished note's size.
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isKeyboardHighlighted ? Color.white : QuillColor.statusRecording)
            } else {
                Circle()
                    .fill(QuillColor.statusRecording)
                    .frame(width: QuillControlSize.statusDot, height: QuillControlSize.statusDot)
            }
        }
    }

}

/// Neutral capsule matching the sidebar's transcription picker.
struct SidebarCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Color.primary.opacity(configuration.isPressed ? 0.12 : 0.06),
                in: Capsule()
            )
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// The list's selection circle for choosing turns of a transcript (#190).
struct TurnSelectionCheckbox: View {
    let isSelected: Bool
    var body: some View { NoteSelectionCheckbox(mark: isSelected ? .selected : .unselected) }
}

private struct NoteSelectionCheckbox: View {
    let mark: NoteListRow.SelectionMark

    var body: some View {
        ZStack {
            switch mark {
            case .selected:
                Circle().fill(Color.accentColor)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
            case .unselected:
                Circle().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1.5)
            case .unavailable:
                Circle()
                    .strokeBorder(
                        Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: 1.5, dash: [2, 2])
                    )
            }
        }
        .frame(width: QuillControlSize.checkbox, height: QuillControlSize.checkbox)
        .accessibilityHidden(true)
        .modifier(UnavailableSelectionHelp(isUnavailable: mark == .unavailable))
    }
}

private struct UnavailableSelectionHelp: ViewModifier {
    let isUnavailable: Bool

    func body(content: Content) -> some View {
        if isUnavailable {
            content.help("Notes that are recording or processing can't be selected.")
        } else {
            content
        }
    }
}

/// Detail pane while several notes are selected.
private struct NoteMultiSelectionPanel: View {
    let count: Int
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 10) {
                ZStack {
                    stackedNote.rotationEffect(.degrees(-9)).offset(x: -8)
                    stackedNote.rotationEffect(.degrees(7)).offset(x: 8)
                    stackedNote
                }
                .frame(width: 74, height: 88)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
                countTitle
                    .font(.system(size: 17, weight: .semibold))
                Text("Click notes in the list to add or remove them.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 260)
            }
            .padding(.bottom, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button(action: onDelete) {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                    deleteLabel
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Color.red.opacity(count == 0 ? 0.4 : 0.9))
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Capsule().fill(
                    QuillTransparency.background(.ultraThinMaterial, reduceTransparency: reduceTransparency)
                ))
                .overlay(Capsule().strokeBorder(toolbarStrokeColor, lineWidth: 0.6))
                .quillShadow(.glass)
            }
            .buttonStyle(.plain)
            .disabled(count == 0)
            .padding(.bottom, 20)
            .overrideCursor(.arrow)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var stackedNote: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(Color(nsColor: .textBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.08), radius: 4, x: 0, y: 2)
            .frame(width: 74, height: 88)
    }

    private var countTitle: Text {
        switch count {
        case 0: return Text("No notes selected")
        case 1: return Text("1 note selected")
        default: return Text(localizedCatalogFormat("%lld notes selected", count))
        }
    }

    private var deleteLabel: Text {
        count == 1 ? Text("Delete Note") : Text(localizedCatalogFormat("Delete %lld Notes", count))
    }

    private var toolbarStrokeColor: Color {
        QuillColor.strokeGlass.color(for: colorScheme)
    }
}

/// The Note Browser's window, for checks that need AppKit focus.
private final class NoteBrowserWindowReference {
    weak var window: NSWindow?

    /// Text is being edited here: the window is key and a text field or
    /// editor has focus.
    var isEditingText: Bool {
        guard let window, window.isKeyWindow else { return false }
        return window.firstResponder is NSText
    }
}

/// Handles Note Browser list shortcuts (⌘A, esc, delete) for its own window only,
/// and never while a text field or text view is editing.
private struct NoteBrowserKeyCommandMonitor: NSViewRepresentable {
    let windowReference: NoteBrowserWindowReference
    let handle: (NoteBrowserKeyCommand) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.windowReference = windowReference
        view.handle = handle
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        nsView.handle = handle
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class MonitorView: NSView {
        var windowReference: NoteBrowserWindowReference?
        var handle: ((NoteBrowserKeyCommand) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            windowReference?.window = window
            if window == nil {
                removeMonitor()
            } else if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self,
                          let window = self.window,
                          event.window === window,
                          !(window.firstResponder is NSText),
                          let command = NoteBrowserKeyCommand(
                            keyCode: event.keyCode,
                            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                            modifierFlags: event.modifierFlags
                          ),
                          self.handle?(command) == true else {
                        return event
                    }
                    return nil
                }
            }
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
            monitor = nil
        }
    }
}

// MARK: - Note Detail View

/// The Note Browser toolbar's work for a note.
enum NoteBrowserToolbarWork {
    /// A retry started during Recover Again waits behind "Recovering…": the
    /// board keeps `.recovering` until the recovery ends, and the retry
    /// starts then. The toolbar shows it as the running retry meanwhile, as
    /// before #886 (#888).
    static func work(_ work: NoteWork, isRetrying: Bool, isAudioOnly: Bool) -> NoteToolbarWork {
        if isRetrying, work.transcription == .recovering, work.cleanup == nil {
            return isAudioOnly ? .transcribing : .retranscribing
        }
        return work.toolbarWork
    }
}

private struct NoteDetailView: View {
    let item: PipelineHistoryItem
    let isSearchActive: Bool
    /// True while the Note Browser search matches this note only in its
    /// saved summary, so the note opens on the Summary tab.
    let prefersSummaryTab: Bool
    /// How far the window's title bar reaches below its designed height;
    /// the header moves down by it (see `TitleBarLayout`).
    let titleBarExtraHeight: CGFloat
    /// Each note's transcription work (#768): what this note shows while it
    /// is transcribed, cleaned up, or recovered.
    @ObservedObject var noteWorkBoard: NoteWorkBoard
    /// Who says what in each note (#190).
    @ObservedObject var speakerLabels: SpeakerLabelController
    let onDelete: () -> Void

    @Environment(\.undoManager) private var undoManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @EnvironmentObject var appState: AppState
    @State private var loadedContent: String?
    @State private var isCopied = false
    @State private var showFileExportSheet = false
    @State private var retryChoiceRequest: RetryChoiceRequest?
    @State private var toastMessage: String?
    @State private var toastUndo: (() -> Void)?
    @State private var toastID: UUID?
    /// Held, not observed: it changes ten times a second during playback.
    @State private var playback = NotePlaybackPosition()
    /// This note's own undo steps, dropped when it leaves the screen.
    @State private var speakerUndoTarget = NSObject()
    @State private var isSelectingTurns = false
    @State private var showSpeakerModelSheet = false
    @State private var showSpeakerSheet = false
    @State private var asksToRedoSpeakers = false
    @State private var asksToDeleteSpeakers = false
    @State private var recentSpeakerNames: [NoteSpeakerNameSuggestions.Item] = []
    /// The title field's draft and what was saved, under the rules both apps
    /// share (`NoteTitleEditorState`, #697). Set to this note on appear.
    @State private var titleEditor = NoteTitleEditorState<UUID>(noteID: UUID(), title: nil)
    @State private var titleDebounceTimer: Timer?
    /// The title the field took from outside it, such as from another Mac;
    /// the field's change to it isn't saved back as an edit.
    @State private var appliedOutsideTitle: String?
    /// The transcript editor has the cursor; a blank one then shows no
    /// "No content" over it.
    @State private var isTranscriptEditorFocused = false
    /// Bumped to put the cursor in the transcript editor.
    @State private var transcriptFocusRequest = 0
    @State private var isHoveringEmptyTranscript = false
    @State private var showDeleteConfirmation = false
    @State private var showDeleteChoice = false
    @State private var showRegenerateEditedConfirmation = false
    @State private var summaryDraftSaver = MeetingSummaryDraftSaver()
    @State private var showUnrecoveredDeleteConfirmation = false
    @State private var selectedContentMode: NoteContentMode = .transcript
    /// Set once the person picks a tab for this note during the current
    /// search, so search-driven tab changes stop overriding their choice.
    @State private var userChoseContentModeDuringSearch = false
    @State private var summaryIssue: QuillUserIssueRecord?
    @State private var isSummaryIssueBannerDismissed = false
    @State private var areSummaryNoticesExpanded = false
    @State private var areTranscriptNoticesExpanded = false
    @State private var highlightedSourceQuote: String?

    private var isError: Bool {
        if case .failed = item.machineStatus { return true }
        return false
    }
    private var isAudioOnly: Bool {
        item.machineStatus == .audioOnly
    }
    /// The toolbar during a retranscription (#689, the table in #690): on
    /// the transcript tab only Cancel stays on; on the summary tab only Copy
    /// stays on. Save and Delete open the same picker from either tab, so
    /// they're off on both, with Regenerate and Create summary.
    @State private var firstSlotPressedAt = Date.distantPast
    @State private var firstSlotChangedAt = Date.distantPast
    private var canCancelRetry: Bool {
        appState.canCancelTranscriptionRetry(item)
    }
    /// Cloud transcription is running, or about to resume, for this note.
    private var isCloudTranscribing: Bool {
        item.machineStatus == .cloudTranscribing && !isCloudTranscriptionStopped
    }
    /// Left cloud-transcribing by an earlier run with no work running for it.
    private var isCloudTranscriptionStopped: Bool {
        appState.isCloudTranscriptionStopped(item)
    }
    private var cloudTranscriptionStoppedPresentation: QuillUserIssuePresentation {
        let title = localizedCatalogString("Cloud Transcription Stopped")
        let hasAudio = retryAvailability != .noAudio
        return QuillUserIssuePresentation(
            title: title,
            body: localizedCatalogString(
                hasAudio
                    ? "Quill couldn't continue transcribing this recording after it restarted. The audio is kept, so you can transcribe it again."
                    : "Quill couldn't continue transcribing this recording after it restarted, and its audio file is missing."
            ),
            suggestion: "",
            compactMessage: title,
            detailsRows: [],
            recoveryAction: hasAudio ? .retryTranscription : .none,
            severity: .error
        )
    }
    private var isRecoveredRecording: Bool { item.isRecoveredRecording }
    private var unrecoveredContext: UnrecoveredRecordingContext? {
        item.unrecoveredRecordingContext
    }
    /// Pieces of this recording remain on disk; deleting the note removes them.
    private var keepsRecordingPieces: Bool {
        item.hasUnrecoveredRecordingPieces
    }
    private var isRecoveringRecording: Bool {
        appState.recoveringRecordingIDs.contains(item.id)
    }
    private var unrecoveredPresentation: QuillUserIssuePresentation? {
        guard let unrecoveredContext else { return nil }
        let startTime = (item.recordingStartedAt ?? item.timestamp)
            .formatted(date: .omitted, time: .shortened)
        let title = unrecoveredContext.localizedTitle()
        return QuillUserIssuePresentation(
            title: title,
            body: unrecoveredContext.localizedBody(startTime: startTime),
            suggestion: "",
            compactMessage: title,
            detailsRows: [],
            recoveryAction: .none,
            severity: .error
        )
    }
    private var recoveredRecordingContext: RecoveredRecordingContext {
        item.recoveredRecordingContext ?? RecoveredRecordingContext(
            mode: .complete,
            interruptionReason: nil
        )
    }
    private var recoveryTitle: String {
        localizedCatalogString(recoveredRecordingContext.titleLocalizationKey)
    }
    private var recoveryPresentation: QuillUserIssuePresentation {
        QuillUserIssuePresentation(
            title: recoveryTitle,
            body: recoveredRecordingContext.localizedResult(),
            suggestion: recoveredRecordingContext.localizedCause() ?? "",
            compactMessage: recoveryTitle,
            detailsRows: [],
            recoveryAction: .retryTranscription,
            severity: .warning
        )
    }
    private var isLiveRecording: Bool { item.postProcessingStatus == "live-recording" }
    private var displayContent: String {
        loadedContent ?? item.postProcessedTranscript
    }
    /// Only spaces or line breaks count as no transcript.
    private var isDisplayedTranscriptBlank: Bool {
        // Stops at the first visible character; transcripts can be long.
        displayContent.allSatisfy(\.isWhitespace)
    }
    private var summaryEnvelope: MeetingSummaryEnvelope? {
        item.meetingSummary
    }
    private var summaryAttempt: MeetingSummaryAttempt? {
        item.meetingSummaryAttempt
    }
    private var currentSummaryAttempt: MeetingSummaryAttempt? {
        guard let summaryAttempt,
              summaryAttempt.isCurrent(sourceFingerprint: appState.meetingSummarySourceFingerprint(for: item)) else {
            return nil
        }
        return summaryAttempt
    }
    private var summaryAvailability: MeetingSummaryAvailability {
        appState.meetingSummaryAvailability(for: item)
    }
    private var showsSummaryTab: Bool {
        summaryEnvelope != nil || (currentSummaryAttempt?.outcome == .failed && currentSummaryAttempt?.issue != nil) || summaryIssue != nil
            || isGeneratingSummary
    }
    private var isSummaryAttemptBannerDismissed: Bool {
        isSummaryNoticeDismissed(.failure)
    }
    private var isGeneratingSummary: Bool {
        appState.meetingSummaryGeneratingNoteIDs.contains(item.id)
    }
    private var isSummaryStale: Bool {
        guard let summaryEnvelope else { return false }
        return appState.isMeetingSummaryStale(summaryEnvelope, for: item)
    }
    private var summaryToolbarAction: SummaryToolbarAction {
        if summaryEnvelope != nil {
            return .regenerate
        }
        if currentSummaryAttempt?.outcome == .failed
            || hasRetryableTransientSummaryIssue {
            return .retry
        }
        return .create
    }
    private var hasRetryableTransientSummaryIssue: Bool {
        guard let summaryIssue else { return false }
        if case .retrySummary = MeetingSummaryIssueAction.resolve(
            summaryIssue.presentation()
        ) {
            return true
        }
        return false
    }
    private var canDeleteSummary: Bool {
        summaryEnvelope != nil
            || (currentSummaryAttempt?.outcome == .failed
                && currentSummaryAttempt?.issue != nil)
    }
    /// What a summary would read. The availability already says when there's
    /// no text to summarize (it reads the summary source, and checks that
    /// before the setting is off), so the Mac reads it from there.
    private var summaryTranscript: NoteSummaryTranscript {
        if isAudioOnly { return .missing }
        return summaryAvailability == .transcriptUnavailable ? .empty : .present
    }
    /// The summary buttons' shared readiness (decision t2): only a ready
    /// summary, or one that's off (pressing says so), can be pressed.
    private var summaryReadiness: NoteSummaryReadiness {
        switch summaryAvailability {
        case .available: .ready
        case .featureDisabled: .featureOff
        case .modelUnavailable: .noModel
        case .transcriptUnavailable: .noTranscript
        case .transcriptionInProgress: .transcribing
        case .generationInProgress: .making
        }
    }
    private var storedAudioURL: URL? {
        appState.noteBrowserStoredAudioURL(for: item)
    }
    @State private var isDownloadingToRetry = false
    private var retryAvailability: NoteBrowserRetryAvailability {
        appState.noteBrowserRetryAvailability(for: item)
    }
    private var actionState: NoteBrowserActionState {
        // Read once for this render: the retry availability, the reason,
        // and whether the audio is on its way all come from it (#771).
        let noteAudioState = appState.noteAudioState(for: item)
        let retryAvailability = appState.noteBrowserRetryAvailability(for: item, audioState: noteAudioState)
        let audioState = retryAvailability == .noAudio ? noteAudioState : nil
        return NoteBrowserActionState(
            hasStoredAudio: storedAudioURL != nil,
            transcript: displayContent,
            retryAvailability: retryAvailability,
            postProcessingEnabled: !appState.disablePostProcessing,
            hasSummary: summaryEnvelope != nil,
            audioUnavailableMessage: audioState?.unavailableMessage,
            isAudioAwaited: audioState?.isAwaited ?? false
        )
    }
    private var issuePresentation: QuillUserIssuePresentation? {
        item.userIssueRecord.map {
            NoteBrowserRecoveryPresentation.presentation(
                for: $0,
                actionState: actionState,
                isTranscriptEdited: $0.recoveryAction == .retryPostProcessing
                    && appState.postProcessingRetryBlocker(for: item) == .transcriptEdited
            )
        }
    }
    private var warningPresentation: QuillUserIssuePresentation? {
        guard let issuePresentation,
              issuePresentation.severity == .warning,
              !isNothingToPostProcess else {
            return nil
        }
        return issuePresentation
    }
    private var isNothingToPostProcess: Bool {
        NoteBrowserRecoveryPresentation.isNothingToPostProcess(item.userIssueRecord)
    }
    private var warningBannerCode: QuillUserIssueCode? {
        item.userIssueRecord?.code
    }
    private var isWarningBannerDismissed: Bool {
        appState.isPostProcessingWarningDismissed(item)
    }
    /// The transcript's notices for this note (shared, QuillNoteCore). It
    /// reads only cheap flags; the warning's presentation is built only when
    /// its row draws.
    private var transcriptNoticeGroup: NoteTranscriptNoticeGroup {
        let isWorkRunning = showsWorkOverText
            || isDownloadingToRetry
            || isRecoveringRecording
            || appState.postProcessingNoteIDs.contains(item.id)
        let postProcessing: NoteTranscriptNotice.PostProcessing?
        if isWorkRunning {
            postProcessing = nil
        } else if isNothingToPostProcess {
            postProcessing = .nothingToCleanUp
        } else if item.userIssueRecord?.severity == .warning, retranscriptionFailure == nil {
            // A failed retry with a warning-level code shows as the failed
            // retranscription, not as a cleanup warning too.
            postProcessing = .warning
        } else {
            postProcessing = nil
        }
        return NoteTranscriptNoticeGroup(
            showsSameAsCurrent: appState.unchangedRetranscriptions[item.id]?
                .matches(item.displayedTranscript) == true,
            postProcessing: postProcessing,
            isDisplayedTranscriptBlank: isDisplayedTranscriptBlank,
            isNothingToCleanUpDismissed: appState.isNoticeDismissed(
                noteID: item.id,
                notice: NoteDismissedNotices.nothingToCleanUp
            ),
            isWarningDismissed: isWarningBannerDismissed,
            isWorkRunning: isWorkRunning,
            showsRetranscriptionFailure: retranscriptionFailure != nil
                && !appState.isRetranscriptionFailureDismissed(item),
            speakers: speakerNotice
        )
    }

    /// The last retranscription failed and the transcript stayed: the
    /// note's status holds an issue marked as a transcription retry over a
    /// transcript that isn't blank (shared rule, quill-universal-private#429).
    private var retranscriptionFailure: QuillUserIssueRecord? {
        NoteRetranscriptionFailure.issue(
            postProcessingStatus: item.postProcessingStatus,
            transcript: item.displayedTranscript
        )
    }

    /// The failure as a warning banner like the post-processing one: titled
    /// "Retranscription failed", its cause and that the transcript stayed
    /// beside it, the issue's suggestion and details behind ⓘ, and Open
    /// Provider Settings when the key, quota, or provider setup is the
    /// problem. Otherwise there's no button and the toolbar's ↻ retries.
    private func retranscriptionFailurePresentation(_ failure: QuillUserIssueRecord) -> QuillUserIssuePresentation {
        let issue = NoteBrowserRecoveryPresentation.presentation(for: failure, actionState: actionState)
        return QuillUserIssuePresentation(
            title: localizedCatalogString(NoteRetranscriptionFailure.titleKey),
            body: [issue.body, localizedCatalogString(NoteRetranscriptionFailure.unchangedKey)]
                .filter { !$0.isEmpty }
                .joined(separator: " "),
            suggestion: issue.suggestion,
            compactMessage: issue.compactMessage,
            detailsRows: issue.detailsRows,
            recoveryAction: NoteRetranscriptionFailure.opensProviderSettings(failure) ? .openProviderSettings : .none,
            severity: .warning
        )
    }

    @ViewBuilder
    private func transcriptNoticeRow(
        _ notice: NoteTranscriptNotice,
        group: NoteTranscriptNoticeGroup
    ) -> some View {
        let expansion = notice == group.notices.first
            ? group.hiddenCount.map { hidden in
                QuillBannerExpansion(
                    hiddenCount: hidden,
                    isExpanded: areTranscriptNoticesExpanded,
                    toggle: {
                        withAnimation(QuillCurve.reveal.animation) {
                            areTranscriptNoticesExpanded.toggle()
                        }
                    }
                )
            }
            : nil
        switch notice {
        case .singleSpeaker, .speakersFailed:
            let isFailure = notice == .speakersFailed
            QuillStatusBanner(
                systemImage: notice.systemImage ?? "info.circle",
                tint: isFailure ? QuillStatusBanner.warningTint : .secondary,
                title: notice.titleKey.map { localizedCatalogString($0) } ?? "",
                detail: {
                    if case .modelDownloadFailed(let error) = speakerLabels.notices[item.id] {
                        return SpeakerLabelSettingsSection.message(error)
                    }
                    return notice.detailKey.map { localizedCatalogString($0) } ?? ""
                }(),
                action: isFailure
                    ? NoteBannerAction(title: localizedCatalogString("Try Again")) { requestSpeakerLabels() }
                    : nil,
                expansion: expansion,
                onDismiss: {
                    areTranscriptNoticesExpanded = false
                    speakerLabels.dismissNotice(item.id)
                }
            )
            .padding(.horizontal, QuillSpacing.space40)
            .padding(.top, QuillSpacing.space14)
        case .sameAsCurrent, .nothingToCleanUp:
            QuillStatusBanner(
                systemImage: notice.systemImage ?? "info.circle",
                tint: .secondary,
                title: notice.titleKey.map { localizedCatalogString($0) } ?? "",
                detail: notice.detailKey.map { localizedCatalogString($0) } ?? "",
                expansion: expansion,
                onDismiss: {
                    if notice == .sameAsCurrent {
                        areTranscriptNoticesExpanded = false
                        appState.dismissUnchangedRetranscriptionNotice(noteID: item.id)
                    } else {
                        appState.dismissNotice(
                            noteID: item.id,
                            notice: NoteDismissedNotices.nothingToCleanUp,
                            fallbackCode: warningBannerCode
                        )
                    }
                }
            )
            .padding(.horizontal, QuillSpacing.space40)
            .padding(.top, QuillSpacing.space14)
        case .warning:
            if let warningPresentation {
                QuillUserIssueView(
                    presentation: warningPresentation,
                    style: .warningBanner,
                    action: {
                        performRecoveryAction(
                            warningPresentation.recoveryAction
                        )
                    },
                    onDismiss: {
                        appState.dismissPostProcessingWarning(item)
                    },
                    expansion: expansion
                )
                .padding(.horizontal, QuillSpacing.space40)
                .padding(.top, QuillSpacing.space16)
            }
        case .retranscriptionFailed:
            if let failure = retranscriptionFailure {
                let presentation = retranscriptionFailurePresentation(failure)
                QuillUserIssueView(
                    presentation: presentation,
                    style: .warningBanner,
                    action: {
                        performRecoveryAction(presentation.recoveryAction)
                    },
                    onDismiss: {
                        appState.dismissRetranscriptionFailure(item)
                    },
                    expansion: expansion
                )
                .padding(.horizontal, QuillSpacing.space40)
                .padding(.top, QuillSpacing.space16)
            }
        }
    }

    private var suggestedCalendarTitleInfo: (suggested: String, applied: String)? {
        NoteTitleResolver.suggestedCalendarTitle(
            for: item,
            isDismissed: appState.isCalendarTitleSuggestionDismissed(item)
        )
    }

    private var increasesContrast: Bool { colorSchemeContrast == .increased }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                noteHeader
                if showsSummaryTab {
                    contentModePicker
                }
                contentArea
                    .overlay {
                        workOverlay
                            // The capsule comes and goes as it did with the
                            // retry set (0.16 s), when the note's work moves
                            // over its text. Only the capsule animates: the
                            // transcript a finished retry saves in the same
                            // change lands at once (#889).
                            .animation(QuillCurve.reveal.animation, value: showsWorkOverText)
                    }
            }
            // The recording's own note has nothing to act on yet, and
            // deleting it mid-recording would bring it back (#437).
            // While comparing summaries, the choice bar is the only action.
            if !NoteToolbarState.isHidden(
                isRecording: appState.isRecordingNote(noteID: item.id),
                isComparingCandidates: (summaryCandidate != nil && isShowingSummaryTab)
                    || (showsTranscriptComparison && !isShowingSummaryTab)
            ), !(isSelectingTurns && !isShowingSummaryTab) {
                floatingToolbar
            }
            if let toastMessage {
                NoteBrowserToastView(
                    message: toastMessage,
                    actionTitle: toastUndo == nil ? nil : "Undo",
                    action: toastUndo
                )
                    .padding(.horizontal, 24)
                    .padding(.bottom, 72)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(101)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            loadContent()
            revealSummaryIfPending()
            applySearchTabPreference(prefersSummaryTab)
        }
        // Labels are loaded, and moved to a transcript that changed.
        .onChange(of: loadedContent) { _ in updateSpeakerLabels() }
        .onAppear { updateSpeakerLabels() }
        .onDisappear { undoManager?.removeAllActions(withTarget: speakerUndoTarget) }
        // New speakers end the undo steps of the earlier ones.
        .onChange(of: speakerLabels.runs[item.id]) { _ in endSpeakerUndo() }
        .modifier(SpeakerConfirmations(
            asksToRedo: $asksToRedoSpeakers, asksToDelete: $asksToDeleteSpeakers,
            onRedo: requestSpeakerLabels,
            onDelete: {
                SpeakerLabelController.askToSaveTyping(in: item.id)
                if speakerLabels.removeLabels(item.id) { endSpeakerUndo() }
            }))
        .onChange(of: speakerLabels.failedChanges[item.id]) { failed in
            guard let failed else { return }
            switch failed.failure {
            case .save: showToast(localizedCatalogString("Could not save the speakers."))
            case .delete: showToast(localizedCatalogString("Could not delete the speakers."))
            }
        }
        // The transcript changed under the sheet, such as from another Mac.
        .onChange(of: noteSpeakerLabels == nil) { isGone in
            if isGone { showSpeakerSheet = false }
        }
        // Read once the note has speakers to name.
        .task(id: speakerLabels.hasLabels(item.id)) {
            guard speakerLabels.hasLabels(item.id) else { return }
            let names = await speakerLabels.recentNames(excluding: item.id)
            recentSpeakerNames = names.map { entry in
                let note = appState.pipelineHistory.first { $0.id == entry.noteID }
                return .init(name: entry.name, detail: note.map { NoteTitleResolver.displayTitle(for: $0) })
            }
        }
        .sheet(isPresented: $showSpeakerModelSheet) {
            SpeakerModelSheet {
                showSpeakerModelSheet = false
                speakerLabels.start(item.id)
            } onCancel: {
                showSpeakerModelSheet = false
            }
        }
        .sheet(isPresented: $showSpeakerSheet) {
            if let labels = noteSpeakerLabels {
                SpeakerManageSheet(
                    labels: labels,
                    suggestions: speakerNameSuggestions,
                    onEdit: editSpeakers,
                    onClose: { showSpeakerSheet = false }
                )
            }
        }
        #if QUILL_DESIGN_SHOTS
        // Design screenshots only: the summary scene opens on its Summary tab.
        .onAppear {
            if DesignSceneFixture.active == .summary || DesignSceneFixture.active == .summaryCompare, showsSummaryTab { switchToSummaryTab() }
            if DesignSceneFixture.active == .speakersManage || DesignSceneFixture.active == .speakersDivide {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showSpeakerSheet = true }
            }
            if DesignSceneFixture.active == .speakersSelecting {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { isSelectingTurns = true }
            }
        }
        #endif
        // A note with no event looks again when opened (#832): the event
        // may have been added to the calendar after the recording.
        .task(id: item.id) {
            // Only a note that stays open: moving through the list with the
            // arrow keys doesn't send a request per note.
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            appState.lookUpCalendarMatchOnOpen(noteID: item.id)
        }
        .onChange(of: prefersSummaryTab) { newValue in
            applySearchTabPreference(newValue)
        }
        .onChange(of: isSearchActive) { newValue in
            if !newValue {
                userChoseContentModeDuringSearch = false
            }
        }
        // Follows the transcript as it changes outside the view, including
        // one cleared on another Mac, which arrives with both transcripts
        // empty.
        .onChange(of: item.displayedTranscript) { newValue in
            loadedContent = newValue
        }
        // A Summary tab that goes away (a first summary that didn't finish)
        // hands the view back to the transcript.
        .onChange(of: showsSummaryTab) { shows in
            if !shows, selectedContentMode == .summary {
                selectedContentMode = .transcript
            }
        }
        .onChange(of: item.meetingSummaryJSON) { newValue in
            // Read newValue directly rather than a computed property on self:
            // this closure's captured self can still see the previous item
            // even though SwiftUI already passes the fresh trigger value.
            if newValue == nil {
                selectedContentMode = .transcript
            } else {
                revealSummaryIfPending()
            }
        }
        .onChange(of: selectedContentMode) { newValue in
            if newValue != .transcript {
                highlightedSourceQuote = nil
            }
        }
        .sheet(isPresented: $showFileExportSheet) {
            let audioState = appState.noteAudioState(for: item)
            let downloadsAudio = storedAudioURL == nil && audioState.isInICloud
            NoteFileExportView(
                source: NoteFileExportSource(
                    transcript: displayContent,
                    audioURL: storedAudioURL ?? (downloadsAudio ? appState.storedAudioURL(for: item) : nil),
                    summary: summaryEnvelope.map { MeetingSummaryMarkdownRenderer.render($0) },
                    isSummaryStale: isSummaryStale,
                    audioNeedsDownload: downloadsAudio,
                    audioUnavailableMessage: audioState.unavailableMessage,
                    namedTranscript: speakerText
                ),
                suggestedBaseName: NoteFileExportNaming.suggestedBaseName(
                    customTitle: item.customTitle,
                    calendarTitle: item.calendarMatch?.appliedTitle,
                    timestamp: item.timestamp
                ),
                onDismiss: { showFileExportSheet = false },
                onSaved: { showToast($0) },
                downloadAudio: {
                    guard await appState.downloadNoteAudio(for: item) == nil else { return nil }
                    return appState.noteAudioState(for: item).unavailableMessage
                        ?? localizedCatalogString("Couldn't download this audio. Try again.")
                },
                cancelDownload: { appState.cancelNoteAudioDownload(for: item) },
                onSaveRunning: { appState.noteAudioExportChanged(item.id, isRunning: $0) }
            )
        }
        .sheet(item: $retryChoiceRequest) { request in
            TranscriptionChoiceSheet(
                title: "Transcribe Recording",
                subtitle: NoteTitleResolver.displayTitle(for: item),
                showsSettingNote: true,
                options: request.options,
                fallbackChoice: appState.currentNoteBrowserTranscriptionChoice
            ) { choice in
                retryChoiceRequest = nil
                appState.retryTranscription(item: item, choice: choice, comparesFirst: true)
            } onOpenProviderSettings: {
                retryChoiceRequest = nil
                appState.openProviderSettings()
            } onCancel: {
                retryChoiceRequest = nil
            }
        }
        // The pieces of a recording that could not be recovered go with the
        // note, so this asks first instead of offering an undo.
        .confirmationDialog("Delete this note and its recording pieces?", isPresented: $showUnrecoveredDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { onDelete() }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("The recording pieces Quill couldn't recover will also be deleted. This can't be undone.")
        }
        .confirmationDialog("Delete this note?", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { onDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            if appState.canMoveHistoryEntryToRecentlyDeleted(id: item.id) {
                Text("You can restore it from Recently Deleted for 30 days.")
            } else {
                Text("Deleted notes cannot be recovered.")
            }
        }
        // With a summary, the one trash button asks what to delete. The
        // buttons keep the same order in either tab, and Cancel stays the
        // default so Return never deletes anything.
        .confirmationDialog("Regenerate the edited summary?", isPresented: $showRegenerateEditedConfirmation, titleVisibility: .visible) {
            Button("Make New Summary") { generateSummary(toCompare: true) }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            Text("Quill makes a new summary and shows it next to your current one. You can choose either.")
        }
        .confirmationDialog("What do you want to delete?", isPresented: $showDeleteChoice, titleVisibility: .visible) {
            Button("Delete Summary Only") { deleteSummary() }
            Button("Delete Entire Note", role: .destructive) { onDelete() }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: {
            if appState.canMoveHistoryEntryToRecentlyDeleted(id: item.id) {
                Text("Deleting the entire note moves its recording, transcript, and summary to Recently Deleted. You can restore it for 30 days.")
            } else {
                Text("Deleting the entire note removes its recording, transcript, and summary, and cannot be undone.")
            }
        }
    }

    // MARK: Header

    /// Changes the title editor from outside the field (this note's saved
    /// title, another Mac, a calendar title): a new draft isn't saved back.
    private func updateTitleEditor(_ change: (inout NoteTitleEditorState<UUID>) -> Void) {
        var editor = titleEditor
        change(&editor)
        if editor.draft != titleEditor.draft {
            // A typed title still waiting would save over this one.
            titleDebounceTimer?.invalidate()
            appliedOutsideTitle = editor.draft
        }
        titleEditor = editor
    }

    /// Saves the draft if it has an edit the saved title doesn't.
    private func saveTitleDraft() {
        guard let commit = titleEditor.commit(tidiesDraft: false) else { return }
        appState.updateHistoryItemTitle(id: commit.noteID, title: commit.title ?? "")
        titleEditor.complete(commit)
    }

    private var noteHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            metadataLine

            // Title — auto-save on change
            HorizontallyScrollableTitleField(
                placeholder: NoteTitleResolver.dateTitle(for: item),
                text: $titleEditor.draft
            )
            .frame(minHeight: 38, maxHeight: 38, alignment: .leading)
            .onChange(of: titleEditor.draft) { newValue in
                if newValue == appliedOutsideTitle {
                    appliedOutsideTitle = nil
                    return
                }
                appliedOutsideTitle = nil
                titleDebounceTimer?.invalidate()
                // Saves on the main run loop when it fires, so while the
                // timer is valid an edit is waiting and nothing comes between.
                let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        saveTitleDraft()
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                titleDebounceTimer = timer
            }
            .onAppear {
                updateTitleEditor { $0.synchronize(noteID: item.id, title: item.customTitle) }
            }
            // Leaving the note (another note opens in its place) saves a typed
            // title still waiting for its timer, or one whose save failed.
            .onDisappear {
                titleDebounceTimer?.invalidate()
                saveTitleDraft()
            }
            // The title was saved, or another Mac renamed the open note.
            .onChange(of: item.customTitle) { newValue in
                updateTitleEditor { $0.synchronize(noteID: item.id, title: newValue) }
            }
            .overrideCursor(.iBeam)

            if let suggestedCalendarTitleInfo {
                NoteCalendarTitleSuggestionRow(
                    label: localizedCatalogString("Calendar suggested title"),
                    title: suggestedCalendarTitleInfo.suggested,
                    applyLabel: localizedCatalogString("Apply"),
                    strings: .mac,
                    onApply: {
                        updateTitleEditor { $0.draft = suggestedCalendarTitleInfo.applied }
                        appState.applyCalendarTitleSuggestion(item, title: suggestedCalendarTitleInfo.applied)
                    },
                    onDismiss: { appState.dismissCalendarTitleSuggestion(item) }
                )
                .padding(.top, 2)
            }

            // The player when the audio is here, a download bar when it is in
            // iCloud, and nothing for a note without audio.
            if item.audioFileName != nil {
                NoteAudioBar(item: item, downloader: appState.noteAudioDownloader, onMessage: { showToast($0) }, position: playback)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, QuillSpacing.space40)
        // Under the transparent title bar, just below the traffic lights' row,
        // and below the title bar's band where it is taller than designed.
        .padding(.top, QuillSpacing.space32 + titleBarExtraHeight)
        .padding(.bottom, QuillSpacing.space14)
        .overlay(alignment: .bottom) {
            Divider().opacity(QuillContrast.opacity(0.4, increased: increasesContrast))
        }
    }

    /// The shared meta line (QuillNoteUI, #736 step 9), in the iPhone's
    /// colors on both apps (decision 2026-12-12).
    ///
    /// A live recording adds nothing here (#537): the menu bar, the
    /// overlay, the list row and the empty body's "Recording" title show
    /// it, and a badge with a timer would wrap the metadata line. Work in
    /// progress adds nothing either (#578): the transcript's progress
    /// overlay (retranscribing, recovering), the Transcript tab's
    /// indicator while the Summary tab shows, and the empty body's
    /// progress (cloud transcription) show it. A failed note shows no
    /// indicator: its centered empty state already says what happened.
    private var metadataLine: some View {
        let detailTimestamp = NoteTimestampFormatter.detailTimestamp(for: item)
        let tags = metaTags.tags
        let recoveredText = localizedCatalogString("Recording recovered after an unexpected shutdown")
        return NoteDetailMetaLine(
            timestamp: detailTimestamp,
            tags: tags.map {
                NoteDetailMetaTag(
                    label: metaTagText($0.label),
                    isActive: $0.isActive,
                    help: localizedCatalogString($0.helpKey)
                )
            },
            showsRecoveredIndicator: isRecoveredRecording,
            recoveredHelp: recoveredText,
            // VoiceOver reads the line once, the tags in words, not the
            // abbreviations.
            accessibilityLabel: ([detailTimestamp, Self.spokenText(tags)]
                + (isRecoveredRecording ? [recoveredText] : []))
                .joined(separator: ", ")
        )
    }

    /// The shared tag rules (QuillNoteCore), the same as the iPhone's.
    private var metaTags: NoteMetaTags {
        NoteMetaTags(
            isAudioOnly: isAudioOnly,
            usedLocalTranscription: item.usedLocalTranscription,
            usedContextCapture: item.usedContextCapture,
            usedPostProcessing: item.usedPostProcessing,
            languageCode: item.transcriptionLanguageCode
        )
    }

    private func metaTagText(_ label: NoteMetaTags.Label) -> String {
        switch label {
        case .verbatim(let text): return text
        case .key(let key): return localizedCatalogString(key)
        }
    }

    /// The metadata row spelled out, such as "Local transcription, Context
    /// capture disabled, LLM post-processing enabled, Transcription language: KO".
    private static func spokenText(_ tags: [NoteMetaTags.Tag]) -> String {
        tags.map { tag in
            switch tag.spoken {
            case .key(let key):
                return localizedCatalogString(key)
            case .transcriptionLanguage(let code):
                return localizedCatalogFormat(NoteMetaTags.Spoken.transcriptionLanguageFormatKey, code)
            }
        }
        .joined(separator: ", ")
    }

    // MARK: Content

    /// Shown only with a Summary tab.
    private var contentModePicker: some View {
        NoteContentTabs(
            mode: userContentModeSelection,
            transcript: localizedCatalogString("Transcript"),
            summary: localizedCatalogString("Summary"),
            label: localizedCatalogString("Note Content")
        ) {
            transcriptTabIndicator
        } summarySign: {
            summaryTabIndicator
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, QuillSpacing.space40)
        .padding(.top, QuillSpacing.space12)
        .padding(.bottom, QuillSpacing.space4)
    }

    /// While the Summary tab is open: a spinner when the note is being
    /// retranscribed, a dot when a new transcript waits to be chosen.
    @ViewBuilder
    private var transcriptTabIndicator: some View {
        if isShowingSummaryTab {
            if showsRetryWorkStatus {
                NoteWorkStatusIndicator(workStatusPresentation(retryingWorkStatus))
            } else if transcriptCandidate != nil {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
                    .help("A new transcript is ready to choose")
                    .accessibilityLabel(Text("A new transcript is ready to choose"))
            }
        }
    }

    /// The Summary tab is selected and exists.
    private var isShowingSummaryTab: Bool {
        selectedContentMode == .summary && showsSummaryTab
    }


    @ViewBuilder
    private var summaryTabIndicator: some View {
        if selectedContentMode != .summary {
            if isGeneratingSummary {
                NoteWorkStatusIndicator(workStatusPresentation(summaryWorkStatus))
            } else if summaryCandidate != nil {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 6, height: 6)
                    .help("A new summary is ready to choose")
                    .accessibilityLabel(Text("A new summary is ready to choose"))
            }
        }
    }

    private var contentArea: some View {
        Group {
            if loadedContent == nil {
                VStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else if selectedContentMode == .summary && showsSummaryTab {
                summaryContentArea
            } else {
                transcriptContentArea
            }
        }
    }

    @ViewBuilder
    private var transcriptContentArea: some View {
        if showsTranscriptComparison, let transcriptCandidate {
            TranscriptComparisonView(
                current: displayContent,
                candidate: transcriptCandidate,
                speakers: noteSpeakerLabels.flatMap { $0.isHidden ? nil : $0 },
                isFittingSpeakers: speakerLabels.isFitting(item.id),
                fitSpeakers: {
                    await speakerLabels.fitAhead(item.id, to: transcriptCandidate)
                },
                onKeepCurrent: {
                    appState.discardTranscriptionCandidate(noteID: item.id)
                },
                onUseNew: { useNewTranscript() }
            )
            .id(item.id)
        } else if displayContent.isEmpty && !item.keepsTranscriptEditorWhenEmpty {
            emptyContentState
        } else {
            VStack(spacing: 0) {
                // The transcript's notices, from the shared table: none while
                // a retranscription or cleanup runs; several fold behind
                // "+N" on the leading one, like the Summary tab's notices.
                let notices = transcriptNoticeGroup
                ForEach(notices.shown(isExpanded: areTranscriptNoticesExpanded), id: \.self) { notice in
                    transcriptNoticeRow(notice, group: notices)
                }
                .onChange(of: notices.folds) { folds in
                    // A new group starts folded behind "+N".
                    if !folds { areTranscriptNoticesExpanded = false }
                }
                if let labels = noteSpeakerLabels, !labels.isHidden {
                    SpeakerTranscriptView(
                        noteID: item.id,
                        labels: labels,
                        suggestions: speakerNameSuggestions,
                        highlightedQuote: highlightedSourceQuote,
                        bottomInset: Self.floatingToolbarClearance + QuillSpacing.space20,
                        topFadeHeight: Self.contentTopFadeHeight,
                        position: playback,
                        isSelecting: $isSelectingTurns,
                        onEdit: editSpeakers,
                        onTextChange: { turn, text in
                            saveTyped(text, in: turn)
                        },
                        onManage: { showSpeakerSheet = true }
                    )
                } else {
                    hiddenSpeakersRow
                    NoteTextView(
                        text: displayContent,
                        bottomInset: Self.floatingToolbarClearance,
                        highlightedSourceQuote: highlightedSourceQuote,
                        focusRequest: transcriptFocusRequest,
                        onFocusChange: { isTranscriptEditorFocused = $0 }
                    ) { edited in
                        loadedContent = edited
                        appState.updateTranscript(id: item.id, text: edited)
                    }
                    // Scrolled text dissolves under the header, like Settings.
                    .topScrollFade(height: Self.contentTopFadeHeight)
                    .overlay {
                        // A finished note with no transcript shows "No content"
                        // until its editor has the cursor; clicking anywhere in
                        // the area puts it there. The toolbar below still offers
                        // transcribing again.
                        if item.keepsTranscriptEditorWhenEmpty,
                           isDisplayedTranscriptBlank,
                           !isTranscriptEditorFocused {
                            emptyTranscriptPlaceholder
                        }
                    }
                }
            }
        }
    }

    // MARK: Speakers

    /// The labels that fit the transcript on screen.
    private var noteSpeakerLabels: NoteSpeakerLabels? {
        speakerLabels.labels(for: item.id, transcript: displayContent)
    }

    private func updateSpeakerLabels() {
        speakerLabels.load(item.id)
        guard let loadedContent else { return }
        speakerLabels.update(item.id, transcript: loadedContent)
    }

    private var speakerNameSuggestions: NoteSpeakerNameSuggestions {
        var seen = Set<String>()
        let attendees = (item.calendarMatch?.attendees ?? []).compactMap { attendee in
            MeetingSummaryCalendarContext.attendeeLabel(displayName: attendee.displayName, email: attendee.email)
        }.filter { seen.insert($0).inserted }
        return NoteSpeakerNameSuggestions(
            attendees: attendees.map { .init(name: $0, detail: nil) }, recent: recentSpeakerNames)
    }

    /// Applies a correction, with Undo in the toast and in the Edit menu.
    private func editSpeakers(_ message: String, _ change: (inout NoteSpeakerLabels) -> Void) {
        // Joining turns takes away the place of text typed just now.
        SpeakerLabelController.askToSaveTyping(in: item.id)
        guard let before = speakerLabels.edit(item.id, transcript: displayContent, change) else { return }
        let noteID = item.id
        let controller = speakerLabels
        offerSpeakerUndo(message) { controller.restore(before, for: noteID, transcript: displayContent) }
    }

    /// Undo in the toast and in the Edit menu; using one uses up the other.
    private func offerSpeakerUndo(_ message: String, _ restore: @escaping () -> Void) {
        let undo: () -> Void = {
            toastMessage = nil
            toastUndo = nil
            restore()
        }
        undoManager?.registerUndo(withTarget: speakerUndoTarget) { _ in
            MainActor.assumeIsolated { undo() }
        }
        undoManager?.setActionName(message)
        showToast(message) { [undoManager] in
            if let undoManager, undoManager.canUndo, undoManager.undoActionName == message {
                undoManager.undo()
            } else {
                undo()
            }
        }
    }

    private func endSpeakerUndo() {
        undoManager?.removeAllActions(withTarget: speakerUndoTarget)
        if toastUndo != nil {
            toastMessage = nil
            toastUndo = nil
        }
    }

    /// The speaker button's menu once the note has speakers.
    private func speakerMenu(_ actionState: NoteBrowserActionState) -> [[NoteToolbarMenuItem]] {
        let isHidden = speakerLabels.hiddenSpeakerCount(item.id) != nil
        return NoteSpeakerCommand.menu(isHidden: isHidden).map { group in
            group.map { command in
                let unavailable: String? = switch command {
                case .edit:
                    NoteSpeakerCommand.editUnavailableKey(
                        isHidden: isHidden, hasLabelsShown: noteSpeakerLabels != nil,
                        isFitting: speakerLabels.isFitting(item.id))
                        .map { localizedCatalogString($0) }
                case .findAgain: speakerLabelsUnavailable(actionState)
                case .hide, .show, .delete: nil
                }
                return .init(localizedCatalogString(command.titleKey), unavailable: unavailable) { run(command) }
            }
        }
    }

    private func run(_ command: NoteSpeakerCommand) {
        switch command {
        case .edit: showSpeakerSheet = true
        case .findAgain: if !tellsSpeakersAreOff() { asksToRedoSpeakers = true }
        case .hide, .show: speakerLabels.setHidden(command == .hide, for: item.id)
        case .delete: asksToDeleteSpeakers = true
        }
    }

    /// Typing in a turn changes the note's transcript, as in the plain one.
    private func saveTyped(_ text: String, in turn: UUID) {
        let previous = displayContent
        let before = speakerLabels.undoPoint(item.id, transcript: previous)
        guard let transcript = speakerLabels.type(text, in: turn, of: item.id, transcript: previous)
        else { return }
        loadedContent = transcript
        appState.updateTranscript(id: item.id, text: transcript)
        // The cleared turn's own undo steps went with it.
        guard let before, text.allSatisfy(\.isWhitespace) else { return }
        let noteID = item.id
        let controller = speakerLabels
        offerSpeakerUndo(localizedCatalogString("Deleted what was said")) {
            // Only while nothing else changed the text since.
            guard displayContent == transcript else { return }
            loadedContent = previous
            appState.updateTranscript(id: noteID, text: previous)
            controller.restore(before, for: noteID, transcript: previous)
        }
    }

    /// Why the speakers can't be found now, or nil when they can.
    private func speakerLabelsUnavailable(_ actionState: NoteBrowserActionState) -> String? {
        let reason = NoteSpeakersUnavailable.reason(
            isSupported: speakerLabels.isSupported,
            // A failed retranscription keeps its text, and that text can
            // have speakers.
            hasTranscript: !isAudioOnly && !isDisplayedTranscriptBlank
                && (noteWork.isActive || !item.isIncompleteTranscription),
            isWorkRunning: noteWork.isActive || isGeneratingSummary || speakerLabels.isBusy(item.id)
                || appState.postProcessingNoteIDs.contains(item.id),
            supportsLanguage: SpeakerPipelineRules.supports(
                language: item.spokenLanguage?.languageCode ?? item.transcriptionLanguageCode),
            hasRecording: storedAudioURL != nil || appState.noteAudioState(for: item).isInICloud)
        switch reason {
        case nil: return nil
        case .device:
            return localizedCatalogString("Speaker labels need macOS 14 or later on a Mac with Apple silicon.")
        case .noRecording:
            if let message = actionState.audioUnavailableMessage { return message }
            fallthrough
        default: return reason?.reasonKey.map { localizedCatalogString($0) }
        }
    }

    /// Off in Settings, the button stays and says how to turn it on, like
    /// the summary's.
    private func tellsSpeakersAreOff() -> Bool {
        guard appState.disableSpeakerLabels else { return false }
        showToast(localizedCatalogString(
            "Speakers are off. Turn them on in Model Settings to find speakers."
        ))
        return true
    }

    private func requestSpeakerLabels() {
        guard !tellsSpeakersAreOff() else { return }
        if speakerLabels.model == .notInstalled {
            showSpeakerModelSheet = true
        } else {
            speakerLabels.start(item.id)
        }
    }

    private var speakerWorkPresentation: NoteWorkStatus.Presentation? {
        guard let work = speakerLabels.work[item.id] else { return nil }
        let status: NoteWorkStatus
        if speakerLabels.isWaitingForModel(item.id), case .downloading(let bytes) = speakerLabels.model {
            status = .downloadingSpeakerModel(
                NoteWorkProgress(fraction: Double(bytes) / Double(SpeakerLabelModel.totalBytes)))
        } else {
            status = .findingSpeakers(work.progress.flatMap { NoteWorkProgress(fraction: $0) })
        }
        return status.presentation(localize: { localizedCatalogString($0) })
    }

    /// What finding the speakers ended with, for the transcript's notices.
    private var speakerNotice: NoteTranscriptNotice? {
        guard !speakerLabels.isBusy(item.id) else { return nil }
        switch speakerLabels.notices[item.id] {
        case .singleSpeaker: return .singleSpeaker
        case .failed, .modelDownloadFailed: return .speakersFailed
        case nil: return nil
        }
    }

    @ViewBuilder
    private var hiddenSpeakersRow: some View {
        if let count = speakerLabels.hiddenSpeakerCount(item.id) {
            HStack {
                Text(verbatim: localizedCatalogFormat("%lld speakers · Hidden", Int64(count)))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    speakerLabels.setHidden(false, for: item.id)
                } label: { Label("Show Speakers", systemImage: "eye") }
                    .buttonStyle(SidebarCapsuleButtonStyle())
            }
            .padding(.horizontal, QuillSpacing.space40)
            .padding(.top, QuillSpacing.space10)
        }
    }

    /// A retranscribed transcript waiting to be chosen (#457).
    private var transcriptCandidate: String? {
        appState.transcriptionCandidates[item.id]
    }

    /// The comparison needs a current transcript to show; without one the
    /// tab keeps its usual content and toolbar.
    private var showsTranscriptComparison: Bool {
        transcriptCandidate != nil && !displayContent.isEmpty
    }

    private var summaryCandidate: MeetingSummaryCandidate? {
        appState.meetingSummaryCandidates[item.id]
    }

    private var summaryContentArea: some View {
        Group {
            if let summaryEnvelope, let summaryCandidate {
                VStack(spacing: 0) {
                    // Said before the choice: the current summary may be whole.
                    if summaryCandidate.envelope.isIncomplete == true {
                        QuillStatusBanner(
                            systemImage: NoteSummaryNotice.incomplete.systemImage,
                            tint: summaryNoticeTint(.incomplete),
                            title: localizedCatalogString("Part of this meeting is missing from the new summary."),
                            detail: localizedCatalogString(NoteSummaryNotice.incomplete.detailKey ?? "")
                        )
                        .padding(.horizontal, QuillSpacing.space40)
                        .padding(.top, QuillSpacing.space12)
                    }
                    MeetingSummaryComparisonView(
                        current: summaryEnvelope,
                        candidate: summaryCandidate.envelope,
                        sourceQuoteIsValid: { quote in
                            MeetingSummarySourceLocator.range(
                                of: quote,
                                in: displayContent
                            ) != nil
                        },
                        onKeepCurrent: {
                            appState.discardMeetingSummaryCandidate(noteID: item.id)
                        },
                        onUseNew: { useNewSummary() }
                    )
                }
                .id(item.id)
            } else if let summaryEnvelope {
                MeetingSummaryView(
                    envelope: summaryEnvelope,
                    isEditable: !isGeneratingSummary,
                    sourceQuoteIsValid: { quote in
                        MeetingSummarySourceLocator.range(
                            of: quote,
                            in: displayContent
                        ) != nil
                    },
                    onToggleAction: { actionID, isCompleted in
                        do {
                            try appState.setMeetingSummaryActionCompleted(
                                noteID: item.id,
                                actionID: actionID,
                                isCompleted: isCompleted
                            )
                        } catch {
                            showToast(localizedCatalogString(
                                "Could not update action item."
                            ))
                        }
                    },
                    onEditContent: { content in
                        do {
                            try appState.updateMeetingSummaryContent(
                                noteID: item.id,
                                content: content
                            )
                            return true
                        } catch {
                            showToast(localizedCatalogString(
                                "Could not save the summary."
                            ))
                            return false
                        }
                    },
                    onRevert: {
                        do {
                            try appState.revertMeetingSummaryToOriginal(noteID: item.id)
                        } catch {
                            showToast(localizedCatalogString(
                                "Could not save the summary."
                            ))
                        }
                    },
                    onViewSource: viewSource,
                    draftSaver: summaryDraftSaver
                ) {
                    summaryNotices
                }
                // Each note edits its own summary; never carry a draft over.
                .id(item.id)
                .topScrollFade(height: Self.contentTopFadeHeight)
            } else if let attempt = currentSummaryAttempt,
                      let presentation = attempt.issuePresentation() {
                summaryFailureContent(presentation: presentation)
            } else if let summaryIssue {
                summaryFailureContent(presentation: summaryIssue.presentation())
            } else {
                // The first summary is still being made: keep the tab's full
                // size so the progress layer sits where it does elsewhere.
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Summary notices

    /// The saved summary's notices, most important first. Several at once
    /// show as one line with a "+N" pill that reveals the rest.
    private typealias SummaryNoticeKind = AppState.SummaryNoticeKind

    /// A newer failed attempt, or an issue from this session, shown above
    /// the summary that is still saved.
    private var summaryFailureNoticePresentation: QuillUserIssuePresentation? {
        let failedAttemptPresentation = currentSummaryAttempt?.outcome == .failed
            ? currentSummaryAttempt?.issuePresentation()
            : nil
        guard let presentation = summaryIssue?.presentation()
            ?? failedAttemptPresentation else {
            return nil
        }
        let isDismissed = summaryIssue != nil
            ? isSummaryIssueBannerDismissed
            : isSummaryAttemptBannerDismissed
        return isDismissed ? nil : presentation
    }

    /// A dismissal lasts while the condition is unchanged: another failed
    /// attempt, transcript edit, or new summary brings the notice back.
    private func summaryNoticeDismissalCondition(_ kind: SummaryNoticeKind) -> String {
        switch kind {
        case .unchanged:
            // Dismissed through the workflow's state instead, never recorded.
            return ""
        case .failure:
            return "\(currentSummaryAttempt?.occurredAt.timeIntervalSince1970 ?? 0)"
        case .stale:
            return appState.meetingSummarySourceFingerprint(for: item)
        case .incomplete, .unverifiedEvidence, .featureDisabled, .modelUnavailable:
            return "\(summaryEnvelope?.generatedAt.timeIntervalSince1970 ?? 0)"
        }
    }

    /// The notice as every device dismisses it (#745), or nil for the
    /// same-summary notice, which syncs as its own marker. The notices about
    /// this Mac's own settings sync too: they show only where the setting
    /// holds, and once dismissed they stay closed for this summary on every
    /// device.
    private func syncedSummaryNotice(_ kind: SummaryNoticeKind) -> NoteNoticeDismissals.Notice? {
        kind.syncedDismissal(
            failedAttemptAt: currentSummaryAttempt?.occurredAt,
            sourceFingerprint: appState.meetingSummarySourceFingerprint(for: item),
            summaryGeneratedAt: summaryEnvelope?.generatedAt
        )
    }

    private func isSummaryNoticeDismissed(_ kind: SummaryNoticeKind) -> Bool {
        appState.isSummaryNoticeDismissed(
            noteID: item.id,
            kind: kind,
            condition: summaryNoticeDismissalCondition(kind),
            synced: syncedSummaryNotice(kind)
        )
    }

    private func dismissSummaryNotice(_ kind: SummaryNoticeKind) {
        appState.dismissSummaryNotice(
            noteID: item.id,
            kind: kind,
            condition: summaryNoticeDismissalCondition(kind),
            synced: syncedSummaryNotice(kind)
        )
    }

    private var visibleSummaryNotices: [SummaryNoticeKind] {
        guard let summaryEnvelope else { return [] }
        let setting: NoteSummaryNotice.Setting
        switch summaryAvailability {
        case .featureDisabled: setting = .featureDisabled
        case .modelUnavailable: setting = .modelUnavailable
        default: setting = .ready
        }
        let kinds = NoteSummaryNotice.notices(
            hasSummary: true,
            // A same-result regeneration leads, like the transcript's.
            showsUnchanged: appState.unchangedMeetingSummaries[item.id]?.matches(
                summaryGeneratedAt: summaryEnvelope.generatedAt
            ) == true,
            hasCurrentFailure: summaryFailureNoticePresentation != nil,
            isStale: isSummaryStale,
            isIncomplete: summaryEnvelope.isIncomplete == true,
            isUnverifiedEvidence: summaryEnvelope.effectiveEvidenceVerification == .unverified,
            setting: setting
        )
        return kinds.filter { kind in
            kind == .unchanged || kind == .failure || !isSummaryNoticeDismissed(kind)
        }
    }

    @ViewBuilder
    private var summaryNotices: some View {
        let notices = visibleSummaryNotices
        if notices.isEmpty, !isGeneratingSummary,
           speakerLabels.summarySpeakersChanged(item.id, transcript: displayContent) {
            // The same look as the stale notice, after the others.
            QuillStatusBanner(
                systemImage: "exclamationmark.triangle.fill", tint: QuillStatusBanner.warningTint,
                title: localizedCatalogString("The speakers changed after this summary was made"), detail: "",
                action: summaryReadiness == .ready
                    ? NoteBannerAction(title: localizedCatalogString("Regenerate Summary")) { handleSummaryAction() }
                    : nil,
                onDismiss: { speakerLabels.acceptSummarySpeakers(item.id, transcript: displayContent) }
            )
        }
        if let first = notices.first {
            VStack(alignment: .leading, spacing: 6) {
                summaryNoticeRow(
                    first,
                    expansion: notices.count > 1
                        ? QuillBannerExpansion(
                            hiddenCount: notices.count - 1,
                            isExpanded: areSummaryNoticesExpanded,
                            toggle: {
                                withAnimation(QuillCurve.reveal.animation) {
                                    areSummaryNoticesExpanded.toggle()
                                }
                            }
                        )
                        : nil
                )
                if areSummaryNoticesExpanded {
                    ForEach(Array(notices.dropFirst()), id: \.self) { kind in
                        summaryNoticeRow(kind, expansion: nil)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func summaryNoticeRow(
        _ kind: SummaryNoticeKind,
        expansion: QuillBannerExpansion?
    ) -> some View {
        if kind == .failure {
            if let presentation = summaryFailureNoticePresentation {
                let summaryAction = summaryIssueAction(for: presentation)
                QuillUserIssueView(
                    presentation: presentation,
                    style: .warningBanner,
                    action: summaryAction.action,
                    actionTitleOverride: summaryAction.actionTitleOverride,
                    onDismiss: {
                        if summaryIssue != nil {
                            isSummaryIssueBannerDismissed = true
                        } else {
                            dismissSummaryNotice(.failure)
                        }
                    },
                    expansion: expansion
                )
            }
        } else {
            QuillStatusBanner(
                systemImage: kind.systemImage,
                tint: summaryNoticeTint(kind),
                title: localizedCatalogString(kind.titleKey ?? ""),
                detail: localizedCatalogString(kind.detailKey ?? ""),
                // "View Models" when the setting is off or the model is
                // missing, as on the iPhone (decision s2).
                action: kind.action.map { action in
                    NoteBannerAction(title: localizedCatalogString(action.titleKey)) {
                        switch action {
                        case .openModels: performRecoveryAction(.openModelsSettings)
                        }
                    }
                },
                expansion: expansion,
                onDismiss: {
                    if kind == .unchanged {
                        areSummaryNoticesExpanded = false
                        appState.dismissUnchangedMeetingSummaryNotice(noteID: item.id)
                    } else {
                        dismissSummaryNotice(kind)
                    }
                }
            )
        }
    }

    private func summaryNoticeTint(_ kind: SummaryNoticeKind) -> Color {
        switch kind.tint {
        case .warning: return QuillStatusBanner.warningTint
        case .secondary: return .secondary
        }
    }

    private func summaryFailureContent(
        presentation: QuillUserIssuePresentation
    ) -> some View {
        let summaryAction = summaryIssueAction(for: presentation)
        return VStack(spacing: 0) {
            Spacer()
            QuillUserIssueView(
                presentation: presentation,
                style: .full,
                action: summaryAction.action,
                actionTitleOverride: summaryAction.actionTitleOverride
            )
            .padding(.horizontal, QuillSpacing.space60)
            Spacer()
        }
        .padding(.bottom, Self.floatingToolbarClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Scrolled transcript and summary text dissolve over this much under
    /// the note header. Both start at least this far down at rest.
    private static let contentTopFadeHeight: CGFloat = 14

    /// The floating toolbar's height plus its bottom margin. Centered empty
    /// states leave this much room so they sit in the middle of what is
    /// visible above the toolbar, not of the whole pane.
    private static let floatingToolbarHeight = NoteFloatingToolbar.height
    private static let floatingToolbarBottomMargin: CGFloat = 20
    private static let floatingToolbarClearance =
        floatingToolbarHeight + floatingToolbarBottomMargin

    @ViewBuilder
    private var emptyContentState: some View {
        VStack(spacing: QuillSpacing.space14) {
            Spacer()
            if isLiveRecording {
                ZStack {
                    Circle()
                        .fill(QuillColor.statusRecording.opacity(QuillOpacity.statusDisc))
                        .frame(width: QuillControlSize.emptyDisc, height: QuillControlSize.emptyDisc)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(QuillColor.statusRecording.opacity(QuillOpacity.statusGlyph))
                }
                Group {
                    if let startedAt = item.recordingStartedAt {
                        RecordingElapsedTitle(startedAt: startedAt)
                    } else {
                        Text("Recording...")
                    }
                }
                .quillTextStyle(.emptyTitle)
                .foregroundStyle(.secondary)
                Text(verbatim: appState.activeRecordingNoteHint)
                    .quillTextStyle(.emptyDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, QuillSpacing.space60)
            } else if isCloudTranscriptionStopped {
                QuillUserIssueView(
                    presentation: cloudTranscriptionStoppedPresentation,
                    action: retryAvailability == .noAudio ? nil : { retryTranscription() }
                )
                .padding(.horizontal, QuillSpacing.space60)
            } else if isCloudTranscribing
                        || item.machineStatus == .importing
                        || item.isTranscriptionPlaceholder {
                NoteWorkStatusView(workStatusPresentation(processingWorkStatus), style: .centered)
            } else if let unrecoveredContext,
                      let unrecoveredPresentation {
                unrecoveredRecordingState(
                    unrecoveredContext,
                    presentation: unrecoveredPresentation
                )
            } else if isRecoveredRecording {
                // Same empty state as a failed note, with the recovery icon
                // and an action that transcribes the recovered audio.
                QuillUserIssueView(
                    presentation: recoveryPresentation,
                    // No Transcribe while the audio isn't here or in iCloud
                    // yet (#688), like the stopped cloud transcription.
                    action: retryAvailability == .noAudio ? nil : { retryTranscription() },
                    actionTitleOverride: "Transcribe",
                    systemImageOverride: "arrow.clockwise",
                    tintOverride: QuillColor.statusProcessing
                )
                .padding(.horizontal, QuillSpacing.space60)
            } else if isAudioOnly {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(QuillOpacity.statusDisc))
                        .frame(width: QuillControlSize.emptyDisc, height: QuillControlSize.emptyDisc)
                    Image(systemName: "waveform")
                        .font(.system(size: 30, weight: .ultraLight))
                        .foregroundStyle(Color.accentColor.opacity(QuillOpacity.statusGlyph))
                }
                Text("Audio recording")
                    .quillTextStyle(.emptyTitle)
                    .foregroundStyle(.secondary)
                Text("Saved without transcription. You can transcribe it later.")
                    .quillTextStyle(.emptyDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else if isError {
                if let issuePresentation {
                    QuillUserIssueView(
                        presentation: issuePresentation,
                        action: {
                            performRecoveryAction(
                                issuePresentation.recoveryAction
                            )
                        }
                    )
                    .padding(.horizontal, QuillSpacing.space60)
                }
            } else {
                noContentLabel
            }
            Spacer()
        }
        .padding(.bottom, Self.floatingToolbarClearance)
        .frame(maxWidth: .infinity)
    }

    private var emptyTranscriptPlaceholder: some View {
        VStack(spacing: QuillSpacing.space14) {
            Spacer()
            noContentLabel
            Text("Click to type")
                .quillTextStyle(.emptyDetail)
                .foregroundStyle(.tertiary)
                .opacity(isHoveringEmptyTranscript ? 1 : 0)
            Spacer()
        }
        .padding(.bottom, Self.floatingToolbarClearance)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .contentShape(Rectangle())
        .onTapGesture {
            isHoveringEmptyTranscript = false
            transcriptFocusRequest += 1
        }
        .onHover { isHoveringEmptyTranscript = $0 }
        .overrideCursor(.iBeam)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Click to type"))
        .accessibilityAction { transcriptFocusRequest += 1 }
    }

    private var noContentLabel: some View {
        NoteEmptyState(
            systemImage: "doc.text",
            title: localizedCatalogString(NoteEmptyStateCopy.noContent),
            style: .quiet,
            edge: .none
        )
    }

    /// A recording startup recovery could not restore. With no audio left,
    /// the note can only be deleted; with pieces left, it can be recovered
    /// again or the pieces opened in Finder.
    @ViewBuilder
    private func unrecoveredRecordingState(
        _ context: UnrecoveredRecordingContext,
        presentation: QuillUserIssuePresentation
    ) -> some View {
        switch context.kind {
        case .noAudio:
            QuillUserIssueView(
                presentation: presentation,
                action: { showDeleteConfirmation = true },
                actionTitleOverride: "Delete Note"
            )
            .padding(.horizontal, QuillSpacing.space60)
        case .recoveryFailed:
            QuillUserIssueView(
                presentation: presentation,
                action: { recoverRecordingAgain() },
                actionTitleOverride: "Recover Again",
                secondaryAction: {
                    appState.openUnrecoveredRecordingFolder(id: item.id)
                },
                secondaryActionTitle: "Open Folder",
                actionDisabled: !appState.canRecoverRecordingAgain(item),
                secondaryActionDisabled: isRecoveringRecording
            )
            .padding(.horizontal, QuillSpacing.space60)
        }
    }

    private func recoverRecordingAgain() {
        appState.recoverRecordingAgain(id: item.id) { didRecover in
            showToast(localizedCatalogString(
                didRecover ? "Recording recovered" : "Couldn't recover again"
            ))
        }
    }

    /// The note's transcription work, from the board `AppState` keeps
    /// (#768).
    private var noteWork: NoteWork {
        noteWorkBoard.work(for: item.id.uuidString)
    }

    /// The work shows over the note's text, in the capsule, while the Note
    /// Browser transcribes the note again (or an audio-only note for the
    /// first time), and through that retry's cleanup, or while Retry
    /// Post-processing runs. A first transcription shows alone in the empty
    /// note instead, and "Recovering…" has its own layer. Read from the
    /// retry set AppState publishes, so it lasts as long as the retry.
    private var showsWorkOverText: Bool {
        noteWork.isActive && noteWork.transcription != .recovering
            && appState.retryingItemIDs.contains(item.id)
    }

    /// The first transcription, shown alone while the note has no text:
    /// "Transcribing…" without a bar while nothing reports progress yet. A
    /// note without text transcribed again from here reads as its first
    /// transcription, as before the board.
    private var processingWorkStatus: NoteWorkStatus {
        switch noteWork.status {
        case .retranscribing(let progress)?: return .transcribing(progress)
        case .recovering?, nil: return .transcribing(nil)
        case let status?: return status
        }
    }

    /// Transcribing again, or recovering, over the note's text.
    private var retryingWorkStatus: NoteWorkStatus {
        noteWork.status ?? (isAudioOnly ? .transcribing(nil) : .retranscribing(nil))
    }

    private var summaryWorkStatus: NoteWorkStatus {
        summaryEnvelope != nil ? .regeneratingSummary : .creatingSummary
    }

    private func workStatusPresentation(_ status: NoteWorkStatus) -> NoteWorkStatus.Presentation {
        status.presentation(
            localize: { localizedCatalogString($0) },
            locale: Locale(identifier: preferredLocalizedStringLanguage())
        )
    }

    /// The work shown over the note's content.
    private var workOverlay: some View {
        ZStack {
            // Retranscribing covers only the transcript; the
            // Summary tab stays usable meanwhile.
            if showsWorkOverText, selectedContentMode == .transcript || !showsSummaryTab {
                retryingOverlay
            } else if noteWork.transcription == .recovering {
                retryingOverlay
            } else if let speakerWorkPresentation, !isShowingSummaryTab {
                NoteWorkStatusOverlay(speakerWorkPresentation)
            } else if isGeneratingSummary,
                      selectedContentMode == .summary,
                      showsSummaryTab {
                // Same progress look as transcribing again (#262).
                NoteWorkStatusOverlay(workStatusPresentation(summaryWorkStatus))
            }
        }
    }

    /// Covers the note body while it is transcribed again, keeping the
    /// existing content visible underneath (the shared #697 look).
    private var retryingOverlay: some View {
        NoteWorkStatusOverlay(workStatusPresentation(retryingWorkStatus))
    }

    // MARK: Floating Toolbar

    /// The toolbar follows the open tab (#262): each tab's "make again"
    /// action sits first, before the divider, and runs where you can see it.
    private var floatingToolbar: some View {
        // One read of the note's audio for the toolbar's state and labels.
        let actionState = actionState
        let state = NoteToolbarState.make(toolbarInput(actionState))
        return NoteFloatingToolbar(
            state: state,
            labels: toolbarLabels(actionState),
            actions: NoteToolbarActions(
                firstAction: { handleToolbarFirstAction($0) },
                copy: { copyContent() },
                save: { showFileExportSheet = true },
                createSummary: { handleSummaryAction() },
                labelSpeakers: { requestSpeakerLabels() },
                speakerMenu: speakerMenu(actionState),
                delete: { requestDelete() }
            ),
            showsCopyConfirmation: isCopied,
            opaqueBackground: QuillTransparency.opaqueBackgroundColor
        )
        .padding(.bottom, Self.floatingToolbarBottomMargin)
        .zIndex(100)
        // As before #698: the pointer stays on the toolbar at the capsule's edges.
        .contentShape(Capsule())
        .allowsHitTesting(true)
        .overrideCursor(.arrow)
        // A press meant for the slot's last button mustn't land as the next
        // one: transcription can turn into post-processing under the cursor.
        .onChange(of: state.firstSlot) { _ in
            firstSlotChangedAt = Date()
        }
    }

    /// What this note's toolbar shows, for the shared #690 table.
    private func toolbarInput(_ actionState: NoteBrowserActionState) -> NoteToolbarInput {
        var input = baseToolbarInput(actionState)
        input.hasSpeakers = speakerLabels.hasLabels(item.id)
        // Dimmed without a transcript, like ✨.
        if speakerLabels.isSupported {
            input.canLabelSpeakers = speakerLabelsUnavailable(actionState) == nil
        }
        input.isLabellingSpeakers = speakerLabels.isBusy(item.id)
        return input
    }

    private func baseToolbarInput(_ actionState: NoteBrowserActionState) -> NoteToolbarInput {
        NoteToolbarInput(
            tab: isShowingSummaryTab ? .summary : .transcript,
            work: toolbarWork,
            canCancelWork: canCancelToolbarWork,
            transcriptAction: actionState.showsRetryButton ? (isAudioOnly ? .transcribe : .retry) : nil,
            // Audio still uploading from the device that recorded it: the
            // button stays, dimmed, until it can be had (#771).
            canRunTranscriptAction: actionState.canRunRetry,
            // The same rule as both iPhone note screens (#782).
            summary: .make(
                kind: summaryToolbarAction.kind,
                transcript: summaryTranscript,
                canRun: summaryReadiness.allowsPress,
                hasSummaryTab: showsSummaryTab,
                isMakingSummary: isGeneratingSummary,
                // The toolbar hides while comparing; an edited summary asks
                // before it's replaced.
                isBlocked: false,
                hasSummaryToCopy: summaryEnvelope != nil
            ),
            hasTranscriptToCopy: NoteToolbarInput.hasCopyableText(displayContent),
            hasFilesToSave: actionState.canSaveFiles,
            canDelete: !isRecoveringRecording
        )
    }

    /// The note's transcription work: a retranscription from here (or a
    /// resumed one), or the first transcription after its recording.
    private var toolbarWork: NoteToolbarWork {
        NoteBrowserToolbarWork.work(
            noteWork,
            isRetrying: appState.retryingItemIDs.contains(item.id),
            isAudioOnly: isAudioOnly
        )
    }

    /// The Note Browser's retry has work on the board, over the text or
    /// queued behind "Recovering…": the progress slot and the transcript
    /// tab read its status.
    private var showsRetryWorkStatus: Bool {
        noteWork.isActive && appState.retryingItemIDs.contains(item.id)
    }

    /// Whether this note's running work can stop from here: a cleanup
    /// alone, a retranscription, or the first transcription (#699).
    private var canCancelToolbarWork: Bool {
        switch toolbarWork {
        // The Mac reports waiting for cleanup as `.postProcessing`; the
        // iPhone's `.waitingToPostProcess` never comes from here.
        case .postProcessing, .waitingToPostProcess:
            return appState.canCancelPostProcessing(noteID: item.id)
        case .transcribing, .retranscribing:
            // Only one of them can run for the note.
            return canCancelRetry || appState.canCancelFirstTranscription(noteID: item.id)
        case .none, .waitingToTranscribe, .cancelling:
            return false
        }
    }

    private func toolbarLabels(_ actionState: NoteBrowserActionState) -> NoteToolbarLabels {
        var labels = baseToolbarLabels(actionState)
        labels.labelSpeakers = localizedCatalogString("Find Speakers")
        labels.speakers = localizedCatalogString("Speakers")
        labels.labelSpeakersUnavailable = speakerLabelsUnavailable(actionState)
        return labels
    }

    private func baseToolbarLabels(_ actionState: NoteBrowserActionState) -> NoteToolbarLabels {
        NoteToolbarLabels(
            // The work labels come from the shared table (#697), so they
            // read the same as the status they cancel.
            firstAction: { action in
                switch action {
                case .runSummary: summaryToolbarAction.helpText
                case .openModelSetup: localizedCatalogString("Open Models Settings")
                case .transcribe, .retry, .retranscribe, .cancelTranscription,
                     .cancelRetranscription, .cancelPostProcessing, .cancelSummary, .cancelSpeakerLabels:
                    localizedCatalogString(action.labelKey ?? "")
                }
            },
            // While retrying (or recovering) the progress slot says what
            // the overlay says.
            progress: showsRetryWorkStatus
                ? workStatusPresentation(retryingWorkStatus).title
                : localizedCatalogString(toolbarWork.progressLabelKey),
            copy: localizedCatalogString("Copy content"),
            copyUnavailable: localizedCatalogString(
                isShowingSummaryTab ? "No summary text to copy." : "No transcript text to copy."
            ),
            save: localizedCatalogString("Save Files"),
            createSummary: localizedCatalogString("Create Summary"),
            delete: localizedCatalogString("Delete note"),
            // Audio still uploading, or out of reach with sync off: the
            // dimmed Retry says why, as the audio bar does (#771).
            firstActionUnavailableReason: { action in
                switch action {
                case .transcribe, .retry, .retranscribe:
                    actionState.canRunRetry ? nil : actionState.audioUnavailableMessage
                default:
                    nil
                }
            }
        )
    }

    private func handleToolbarFirstAction(_ action: NoteToolbarFirstAction) {
        switch action {
        case .transcribe, .retry, .retranscribe:
            firstSlotPressedAt = Date()
            retryTranscription()
        case .openModelSetup:
            // Only the iPhone offers this today; the Mac routes the same way.
            performRecoveryAction(.openModelsSettings)
        case .runSummary:
            firstSlotPressedAt = Date()
            handleSummaryAction()
        case .cancelTranscription, .cancelRetranscription:
            guard isFirstSlotSettled else { return }
            if canCancelRetry {
                appState.cancelTranscriptionRetry(item: item)
            } else {
                appState.cancelFirstTranscription(noteID: item.id)
            }
        case .cancelPostProcessing:
            guard isFirstSlotSettled else { return }
            appState.cancelPostProcessing(noteID: item.id)
        case .cancelSummary:
            guard isFirstSlotSettled else { return }
            appState.cancelMeetingSummary(noteID: item.id)
        case .cancelSpeakerLabels:
            guard isFirstSlotSettled else { return }
            speakerLabels.cancel(item.id)
        }
    }

    /// A quick second press on the same slot, or one just after it changed,
    /// isn't a Cancel.
    private var isFirstSlotSettled: Bool {
        let now = Date()
        return now.timeIntervalSince(firstSlotPressedAt) > 0.6
            && now.timeIntervalSince(firstSlotChangedAt) > 0.6
    }

    private func requestDelete() {
        if keepsRecordingPieces {
            showUnrecoveredDeleteConfirmation = true
        } else if canDeleteSummary {
            showDeleteChoice = true
        } else {
            showDeleteConfirmation = true
        }
    }

    // MARK: Actions

    private func loadContent() {
        let postProcessed = item.postProcessedTranscript
        let raw = item.rawTranscript
        let fileName = item.transcriptFileName
        let transcriptDirectory = appState.storageLayout.transcriptDirectory
        Task.detached(priority: .userInitiated) {
            let text: String
            if !postProcessed.isEmpty {
                text = postProcessed
            } else if let fileName {
                let fileURL = transcriptDirectory.appendingPathComponent(fileName)
                text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? raw
            } else {
                text = raw
            }
            await MainActor.run { loadedContent = text }
        }
    }

    private func performRecoveryAction(_ action: QuillUserRecoveryAction) {
        switch action {
        case .retryTranscription:
            retryTranscription()
        case .retryPostProcessing:
            switch appState.postProcessingRetryBlocker(for: item) {
            case .postProcessingOff:
                showToast(localizedCatalogString(
                    "Turn on post-processing in Settings to retry."
                ))
            case .noTranscript:
                showToast(localizedCatalogString(
                    "There is no transcript to post-process."
                ))
            case .transcriptEdited:
                // The banner has no Retry then.
                break
            case nil:
                appState.retryPostProcessing(item: item)
            }
        case .openModelsSettings:
            appState.selectedSettingsTab = .models
            NotificationCenter.default.post(name: .showSettings, object: nil)
        case .openProviderSettings:
            appState.openProviderSettings()
        case .openMicrophoneSettings:
            appState.openMicrophoneSettings()
        case .openSpeechRecognitionSettings:
            appState.openSpeechRecognitionSettings()
        case .openScreenRecordingSettings:
            appState.openScreenCaptureSettings()
        case .none:
            break
        }
    }

    /// `afterDownload`: the audio was just downloaded for this retry. It
    /// doesn't download again, so a copy of the note that still looks
    /// remote can't loop.
    private func retryTranscription(afterDownload: Bool = false) {
        switch retryAvailability {
        case .ready:
            appState.retryTranscription(item: item, choice: nil, comparesFirst: true)
        case .needsModelSelection, .needsProviderConfiguration:
            // Transcription is off, or the selected model can't transcribe
            // this file or isn't ready: ask which model to use for this note.
            if let options = appState.noteBrowserRetryOptions(for: item) {
                retryChoiceRequest = RetryChoiceRequest(options: options)
            }
        case .needsModelSetup:
            showToast(
                localizedCatalogString(
                    "Set up a model in Settings to retry transcription."
                )
            )
        case .needsDownload:
            guard !afterDownload else {
                showToast(localizedCatalogString("This recording's audio file is unavailable, so it can't be transcribed."))
                return
            }
            // Downloads the audio first, then retries as usual. More presses
            // while it downloads wait for that one.
            guard !isDownloadingToRetry else { return }
            isDownloadingToRetry = true
            Task { @MainActor in
                let downloaded = await appState.downloadNoteAudio(for: item) != nil
                // Cleared before retrying: the retry would otherwise see the
                // download still running and stop without a word (#688).
                isDownloadingToRetry = false
                guard downloaded else {
                    // A cancelled download says nothing; one that couldn't
                    // finish says why.
                    if let message = appState.noteAudioState(for: item).unavailableMessage { showToast(message) }
                    return
                }
                retryTranscription(afterDownload: true)
            }
        case .noAudio:
            // The button shouldn't show then, but say why if it's pressed
            // (#688), for example while another Mac is still uploading.
            showToast(
                appState.noteAudioState(for: item).unavailableMessage
                    ?? localizedCatalogString("This recording's audio file is unavailable, so it can't be transcribed.")
            )
        }
    }

    private func showToast(_ message: String, undo: (() -> Void)? = nil) {
        let id = UUID()
        toastID = id
        toastUndo = undo
        withAnimation(QuillCurve.reveal.animation) {
            toastMessage = message
        }
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ]
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + (undo == nil ? 2.5 : 5)) {
            guard toastID == id else { return }
            withAnimation(QuillCurve.conceal.animation) {
                toastMessage = nil
                toastUndo = nil
                toastID = nil
            }
        }
    }

    private func viewSource(_ quote: String) {
        guard MeetingSummarySourceLocator.range(
            of: quote,
            in: displayContent
        ) != nil else {
            return
        }
        highlightedSourceQuote = quote
        // Jumping to a source is the user's own choice of tab, so search
        // won't pull the note back to the Summary tab.
        if isSearchActive {
            userChoseContentModeDuringSearch = true
        }
        selectedContentMode = .transcript
    }

    private func handleSummaryAction() {
        guard summaryAvailability != .featureDisabled else {
            showToast(localizedCatalogString(
                "Meeting Summary is off. Turn it on in Model Settings to create a summary."
            ))
            return
        }
        // Regenerating replaces the person's edits, so ask first (#262).
        // Typing still waiting to save counts: save it, then read the
        // summary as saved now rather than this view's earlier copy.
        // If that save fails, stop: the typing stays and the toast says why.
        guard summaryDraftSaver.saveNow() else { return }
        let savedSummary = appState.pipelineHistory.first { $0.id == item.id }?.meetingSummary
        if savedSummary?.isEdited == true {
            showRegenerateEditedConfirmation = true
            return
        }
        // A new summary never replaces a saved one directly: it waits next
        // to it until the person chooses. The first summary is just saved.
        generateSummary(toCompare: savedSummary != nil)
        // Show the work where it happens.
        if selectedContentMode != .summary {
            switchToSummaryTab()
        }
    }

    /// The picker's binding; a tab picked here counts as the person's own
    /// choice for the rest of the current search.
    private var userContentModeSelection: Binding<NoteContentMode> {
        Binding(
            get: { selectedContentMode },
            set: { newValue in
                if isSearchActive {
                    userChoseContentModeDuringSearch = true
                }
                selectedContentMode = newValue
            }
        )
    }

    /// Opens the Summary tab when search matches this note only in its
    /// summary. It never forces the Transcript tab back and never overrides
    /// a tab the person picked during the current search.
    private func applySearchTabPreference(_ prefersSummary: Bool) {
        guard prefersSummary, !userChoseContentModeDuringSearch else { return }
        // The switch runs a turn later, so recheck in case the person picked
        // a tab or jumped to a source in the meantime.
        switchToSummaryTab(unless: { userChoseContentModeDuringSearch })
    }

    private func revealSummaryIfPending() {
        guard appState.consumeMeetingSummaryPendingReveal(id: item.id) else { return }
        switchToSummaryTab()
    }

    private func switchToSummaryTab(unless cancelled: @escaping () -> Bool = { false }) {
        // The tabs are only added once showsSummaryTab flips true. Selecting
        // Summary in the same update as their first appearance can be dropped
        // by the underlying system control, so defer the selection to the
        // next run loop turn once they already exist.
        DispatchQueue.main.async {
            guard !cancelled() else { return }
            selectedContentMode = .summary
        }
    }

    private func summaryIssueAction(
        for presentation: QuillUserIssuePresentation
    ) -> SummaryIssueViewAction {
        switch MeetingSummaryIssueAction.resolve(presentation) {
        case .retrySummary:
            // Same path as the toolbar, so an edited summary asks first.
            return SummaryIssueViewAction(
                action: handleSummaryAction,
                actionTitleOverride: "Retry Summary"
            )
        case .recovery(let recoveryAction):
            return SummaryIssueViewAction(
                action: { performRecoveryAction(recoveryAction) },
                actionTitleOverride: nil
            )
        }
    }

    /// With `toCompare`, the new summary waits next to the edited one
    /// instead of replacing it (#262).
    private func generateSummary(toCompare: Bool = false) {
        let attemptBeforeGeneration = appState.pipelineHistory.first {
            $0.id == item.id
        }?.meetingSummaryAttempt?.occurredAt
        Task { @MainActor in
            do {
                try await appState.generateMeetingSummary(id: item.id, asCandidate: toCompare)
                summaryIssue = nil
                isSummaryIssueBannerDismissed = false
            } catch {
                if let error = error as? MeetingSummaryError, error == .sourceChanged {
                    return
                }
                // Cancelled from the toolbar: nothing failed.
                if Task.isCancelled { return }
                let persistedAttempt = appState.pipelineHistory.first {
                    $0.id == item.id
                }?.meetingSummaryAttempt
                if persistedAttempt?.outcome == .failed,
                   persistedAttempt?.occurredAt != attemptBeforeGeneration,
                   persistedAttempt?.issue != nil {
                    summaryIssue = nil
                    isSummaryIssueBannerDismissed = false
                } else if let error = error as? MeetingSummaryError {
                    summaryIssue = error.userIssue(
                        providerHost: URL(string: appState.apiBaseURL)?.host,
                        modelID: appState.meetingSummaryBackendChoice.modelID,
                        localBackend: appState.meetingSummaryBackendChoice.isLocal
                            ? "Local AI"
                            : nil
                    )
                } else if let error = error as? QuillUserIssueError {
                    summaryIssue = error.record
                } else {
                    summaryIssue = QuillUserIssueRecord(code: .unknown)
                }
                isSummaryIssueBannerDismissed = false
                switchToSummaryTab()
            }
        }
    }

    /// False when saving failed and the comparison should stay open.
    private func useNewTranscript() -> Bool {
        switch appState.acceptTranscriptionCandidate(noteID: item.id) {
        case .saved:
            // Before the view reads the new text, so its speakers are there.
            speakerLabels.showAhead(item.id)
            return true
        case .staleDropped:
            showToast(localizedCatalogString(
                "The transcript changed, so the new transcript wasn't applied."
            ))
            return true
        case .failed:
            return false
        }
    }

    /// False when saving failed and the comparison should stay open.
    private func useNewSummary() -> Bool {
        do {
            try appState.acceptMeetingSummaryCandidate(noteID: item.id)
            return true
        } catch MeetingSummaryError.sourceChanged {
            // The candidate is gone; the current summary shows again.
            showToast(localizedCatalogString(
                "The transcript changed, so the new summary wasn't applied."
            ))
            return true
        } catch {
            showToast(localizedCatalogString("Could not save the summary."))
            return false
        }
    }

    private func deleteSummary() {
        do {
            try appState.deleteMeetingSummary(noteID: item.id)
            appState.forgetSummaryNoticeDismissals(noteID: item.id)
            summaryIssue = nil
            isSummaryIssueBannerDismissed = false
        } catch {
            showToast(localizedCatalogString("Could not delete summary."))
        }
    }

    /// The transcript with speaker names, unless there are none or they're
    /// hidden.
    private var speakerText: String? {
        guard let labels = noteSpeakerLabels, !labels.isHidden else { return nil }
        return labels.namedText(name: SpeakerLabelController.name(of:), time: NoteAudioDuration.text)
    }

    private func copyContent() {
        let content: String
        switch selectedContentMode {
        case .transcript:
            // As it shows: with the speakers unless they're hidden.
            content = speakerText ?? displayContent
        case .summary:
            guard let summaryEnvelope else { return }
            content = MeetingSummaryMarkdownRenderer.render(summaryEnvelope)
        }
        guard !content.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        withAnimation { isCopied = true }
        // The checkmark is visual only; tell VoiceOver too.
        NSAccessibility.post(
            element: NSApplication.shared,
            notification: .announcementRequested,
            userInfo: [
                .announcement: localizedCatalogString("Copied"),
                .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ]
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { isCopied = false }
        }
    }
}

// MARK: - Note Audio Player View (wireframe design)

private enum SummaryToolbarAction {
    case create
    case retry
    case regenerate

    var kind: NoteSummaryKind {
        switch self {
        case .create: .create
        case .retry: .retry
        case .regenerate: .regenerate
        }
    }

    var systemImage: String {
        switch self {
        case .create:
            "sparkles"
        case .retry, .regenerate:
            "arrow.triangle.2.circlepath"
        }
    }

    var helpText: String {
        switch self {
        case .create: localizedCatalogString("Create Summary")
        case .retry: localizedCatalogString("Retry Summary")
        case .regenerate: localizedCatalogString("Regenerate Summary")
        }
    }
}

private struct SummaryIssueViewAction {
    let action: () -> Void
    let actionTitleOverride: String?
}

struct NoteAudioPlayerView: View {
    let audioURL: URL
    /// Runs each time the player actually starts.
    let onPlay: @MainActor () -> Void
    /// The labelled transcript follows the player, and plays from a turn.
    var position: NotePlaybackPosition?

    @Environment(\.colorScheme) private var colorScheme
    @State private var player: AVAudioPlayer?
    @State private var delegate = AudioPlayerDelegate()
    @State private var isPlaying = false
    @State private var duration: TimeInterval = 0
    @State private var elapsed: TimeInterval = 0
    @State private var progressTimer: Timer?
    @State private var volume: Double = 1
    @State private var showVolumePopover = false

    @State private var waveformLevels: [Double] = []

    private var progress: Double {
        guard duration > 0 else { return 0 }
        return min(elapsed / duration, 1.0)
    }

    private var volumeIcon: String {
        if volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.fill" }
        if volume < 0.67 { return "speaker.wave.1.fill" }
        return "speaker.wave.2.fill"
    }

    private var waveform: some View {
        GeometryReader { geo in
            NoteAudioWaveformBars(
                levels: waveformLevels,
                progress: progress,
                playedColor: NoteAudioCardStyle.playedColor,
                unplayedColor: NoteAudioCardStyle.unplayedColor
            )
            // Tap to jump, drag to scrub. minimumDistance 0 makes a plain
            // tap report through onChanged as well as a drag.
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        seek(toFraction: Double(value.location.x / geo.size.width))
                    }
            )
        }
        .frame(height: 44)
        // Keyboard and VoiceOver can move the position too: ←/→ when the
        // waveform has focus, and VoiceOver's adjust gestures, by 5 s.
        .focusable()
        .onMoveCommand { direction in
            switch direction {
            case .left: seek(by: -Self.keyboardSeekStep)
            case .right: seek(by: Self.keyboardSeekStep)
            default: break
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityValue(Text(verbatim: localizedCatalogFormat(
            "%@ of %@",
            formatDuration(elapsed),
            formatDuration(duration)
        )))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(by: Self.keyboardSeekStep)
            case .decrement: seek(by: -Self.keyboardSeekStep)
            @unknown default: break
            }
        }
    }

    private var volumeButton: some View {
        Button { showVolumePopover.toggle() } label: {
            Image(systemName: volumeIcon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Volume")
        .accessibilityLabel(Text("Volume"))
        .popover(isPresented: $showVolumePopover, arrowEdge: .bottom) {
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Slider(value: $volume, in: 0...1)
                    .frame(width: 120)
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .clearsInitialFocus()
        }
    }

    var body: some View {
        NoteAudioPlayerCard(
            isPlaying: isPlaying,
            playLabel: Text("Play"),
            pauseLabel: Text("Pause"),
            onTogglePlay: togglePlayback
        ) {
            NoteAudioTimelineRow(
                timeText: localizedCatalogFormat("%@ / %@", formatDuration(elapsed), formatDuration(duration))
            ) {
                waveform
            }
        } accessory: {
            volumeButton
        }
        .onAppear {
            loadDuration()
            loadWaveform()
            position?.playFrom = { play(from: $0) }
        }
        .onChange(of: volume) { newValue in
            player?.volume = Float(newValue)
        }
        .onDisappear {
            stopPlayback()
            position?.playFrom = nil
        }
    }

    private func loadWaveform() {
        guard FileManager.default.fileExists(atPath: audioURL.path) else { return }
        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: audioURL)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first else { return }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMBitDepthKey: 32
            ]
            let reader: AVAssetReader
            do { reader = try AVAssetReader(asset: asset) } catch { return }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            guard reader.startReading() else { return }

            var samples: [Float] = []
            while let buf = output.copyNextSampleBuffer(),
                  let block = CMSampleBufferGetDataBuffer(buf) {
                let len = CMBlockBufferGetDataLength(block)
                var data = Data(count: len)
                _ = data.withUnsafeMutableBytes { ptr in
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: ptr.baseAddress!)
                }
                data.withUnsafeBytes { ptr in
                    let floats = ptr.bindMemory(to: Float.self)
                    samples.append(contentsOf: floats)
                }
            }

            let levels = AudioWaveformHeights.sliceLevels(from: samples)
            await MainActor.run { waveformLevels = levels }
        }
    }

    private func loadDuration() {
        guard FileManager.default.fileExists(atPath: audioURL.path) else { return }
        Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: audioURL)
            let seconds: Double
            if let cmDuration = try? await asset.load(.duration) {
                seconds = CMTimeGetSeconds(cmDuration)
            } else {
                seconds = 0
            }
            await MainActor.run { duration = seconds }
        }
    }

    private func togglePlayback() {
        if isPlaying {
            pausePlayback()
        } else {
            play()
        }
    }

    /// Lazily creates the player (if needed) and resumes from the current
    /// position so pause keeps its place and seeking before pressing play works.
    @discardableResult
    private func preparedPlayer() -> AVAudioPlayer? {
        if let player { return player }
        guard FileManager.default.fileExists(atPath: audioURL.path) else { return nil }
        guard let p = try? AVAudioPlayer(contentsOf: audioURL) else { return nil }
        delegate.onFinish = { handlePlaybackFinished() }
        p.delegate = delegate
        p.volume = Float(volume)
        p.prepareToPlay()
        player = p
        return p
    }

    private func play() {
        guard let p = preparedPlayer() else { return }
        if p.play() { onPlay() }
        isPlaying = true
        startProgressTimer()
    }

    private func play(from time: TimeInterval) {
        guard let p = preparedPlayer() else { return }
        p.currentTime = min(max(time, 0), p.duration)
        elapsed = p.currentTime
        position?.playingTime = elapsed
        play()
    }

    private func pausePlayback() {
        player?.pause()
        isPlaying = false
        position?.playingTime = nil
        progressTimer?.invalidate()
        progressTimer = nil
        elapsed = player?.currentTime ?? elapsed
    }

    /// Playback reached the end: stop the ticker and rewind to the start so the
    /// next press of play restarts from the beginning.
    private func handlePlaybackFinished() {
        isPlaying = false
        progressTimer?.invalidate()
        progressTimer = nil
        position?.playingTime = nil
        player?.currentTime = 0
        elapsed = 0
    }

    /// Tears the player down entirely. Used when the view goes away.
    private func stopPlayback() {
        player?.stop()
        player = nil
        isPlaying = false
        position?.playingTime = nil
        progressTimer?.invalidate()
        progressTimer = nil
        elapsed = 0
    }

    /// How far arrow keys and VoiceOver's adjust gestures move the playhead.
    private static let keyboardSeekStep: TimeInterval = 5

    private func seek(by seconds: TimeInterval) {
        guard duration > 0 else { return }
        // `elapsed` only updates every 0.1 s while playing; start from the
        // player's actual position so each step is exactly 5 s.
        let current = player?.currentTime ?? elapsed
        seek(toFraction: (current + seconds) / duration)
    }

    /// Moves the playhead to `fraction` (0...1) of the duration. Works whether or
    /// not playback is currently running.
    private func seek(toFraction fraction: Double) {
        // `fraction` comes from location.x / width; guard against a 0-width
        // layout (NaN/Infinity) so we never set a bad AVAudioPlayer.currentTime.
        guard fraction.isFinite, duration > 0, let p = preparedPlayer() else { return }
        let clamped = min(max(fraction, 0), 1)
        let target = clamped * duration
        p.currentTime = target
        elapsed = target
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            elapsed = player?.currentTime ?? 0
            if isPlaying { position?.playingTime = elapsed }
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        Self.formatDuration(t)
    }

    /// `m:ss`, or `h:mm:ss` from an hour; shared with the download bar and
    /// the iPhone (QuillNoteCore).
    static func formatDuration(_ t: TimeInterval) -> String {
        NoteAudioDuration.text(t)
    }
}

private struct NoteBrowserToastView: View {
    let message: String
    var actionTitle: LocalizedStringKey?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .accessibilityLabel(Text(message))
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .underline()
                        .foregroundStyle(.white)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overrideCursor(.pointingHand)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.black.opacity(0.92))
        )
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .accessibilityElement(children: .contain)
    }
}

/// A deletion notice at the bottom of the note list, in the same glass
/// capsule as the note toolbar. With `cancel`, a small Cancel button whose
/// fill drains over the Cancel window shows the time left (#434, #440).
private struct NoteDeletionCapsule: View {
    let message: String
    var cancel: (() -> Void)?
    var countdown: (startedUptime: TimeInterval, duration: TimeInterval)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 10) {
            // Notices like "Wait for … then delete the note" wrap instead of
            // being cut off in the narrow sidebar.
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let cancel {
                Button(action: cancel) {
                    Text("Cancel")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background {
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.primary.opacity(0.08))
                                if let countdown {
                                    CancelCountdownFill(
                                        startedUptime: countdown.startedUptime,
                                        duration: countdown.duration
                                    )
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .overrideCursor(.pointingHand)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, cancel == nil ? 14 : 6)
        .padding(.vertical, 8)
        .frame(minHeight: 36)
        .background {
            // Opaque under Reduce Transparency, like the note toolbar.
            if reduceTransparency {
                shape.fill(QuillTransparency.opaqueBackgroundColor)
            } else {
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
                #else
                shape.fill(.ultraThinMaterial)
                #endif
            }
        }
        .overlay(shape.strokeBorder(strokeColor, lineWidth: 0.6))
        .compositingGroup()
        .quillShadow(.glass)
        .accessibilityElement(children: .contain)
    }

    /// A capsule on one line; a longer notice keeps the rounded ends.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
    }

    private var strokeColor: Color {
        QuillColor.strokeGlass.color(for: colorScheme)
    }
}

/// The part of the Cancel button still filled, from full at `startedUptime`
/// to empty after `duration`. With Reduce Motion it steps once per second.
/// Elapsed time is system awake time, the clock that ends the Cancel window.
private struct CancelCountdownFill: View {
    let startedUptime: TimeInterval
    let duration: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                // Checks a few times a second; the fill itself changes only
                // on whole seconds of the countdown, even after the Mac sleeps.
                TimelineView(.animation(minimumInterval: 0.25)) { _ in
                    fill(remaining: ToastCountdown.steppedRemainingFraction(
                        elapsed: elapsed,
                        duration: duration
                    ))
                }
            } else {
                TimelineView(.animation) { _ in
                    fill(remaining: ToastCountdown.remainingFraction(
                        elapsed: elapsed,
                        duration: duration
                    ))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private var elapsed: TimeInterval {
        ToastCountdown.elapsed(
            sinceUptime: startedUptime,
            now: ProcessInfo.processInfo.systemUptime
        )
    }

    private func fill(remaining: Double) -> some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: geometry.size.width * remaining)
        }
    }
}

// MARK: - Native Text View

struct NoteTextView: NSViewRepresentable {
    let text: String
    /// How much of the bottom a floating toolbar covers. The text runs on
    /// behind it, and its end scrolls up to above it. It is room on screen,
    /// not blank lines in the text, which could be deleted.
    let bottomInset: CGFloat
    let highlightedSourceQuote: String?
    /// A new value puts the cursor in the text.
    let focusRequest: Int
    /// Called when the editor gains or loses the cursor.
    let onFocusChange: ((Bool) -> Void)?
    let onCommit: ((String) -> Void)?

    init(
        text: String,
        bottomInset: CGFloat = 0,
        highlightedSourceQuote: String? = nil,
        focusRequest: Int = 0,
        onFocusChange: ((Bool) -> Void)? = nil,
        onCommit: ((String) -> Void)? = nil
    ) {
        self.text = text
        self.bottomInset = bottomInset
        self.highlightedSourceQuote = highlightedSourceQuote
        self.focusRequest = focusRequest
        self.onFocusChange = onFocusChange
        self.onCommit = onCommit
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCommit: onCommit) }

    /// Switching tabs can remove the editor without it losing focus first:
    /// save what is waiting and report the focus gone.
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        // Not during the SwiftUI update that removes the view.
        let wasFocused = coordinator.isFocused
        DispatchQueue.main.async {
            coordinator.commitPendingEdit()
            if wasFocused { coordinator.onFocusChange?(false) }
        }
    }

    private func configureForTranscriptDisplay(_ textView: NSTextView) {
        textView.isRichText = false
        textView.importsGraphics = false
        textView.enabledTextCheckingTypes = 0
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        // Non-contiguous layout guesses the height of text it hasn't laid out,
        // which for a long transcript of many lines stopped the scroller far
        // before the end. Without it, the rest is laid out in the background
        // right after opening (about 0.3 s for three hours of speech).
        textView.layoutManager?.allowsNonContiguousLayout = false
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        // SwiftUI lays this out below the note header; don't let AppKit add
        // the transparent title bar's height as an extra top inset.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        // The scroller still runs the whole height.
        scrollView.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -bottomInset, right: 0)

        let textView = CursorDeferringTextView()
        configureForTranscriptDisplay(textView)
        textView.setAccessibilityLabel(localizedCatalogString("Transcript"))
        textView.isEditable = true
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = .width
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainerInset = NSSize(width: QuillSpacing.space40, height: QuillSpacing.space20)
        textView.delegate = context.coordinator

        scrollView.documentView = textView
        applyText(text, to: textView)
        context.coordinator.applyHighlight(
            highlightedSourceQuote,
            to: textView
        )
        context.coordinator.lastFocusRequest = focusRequest
        textView.onFocusChange = { [weak coordinator = context.coordinator, weak textView] focused in
            guard let textView else { return }
            coordinator?.focusChanged(focused, in: textView)
        }
        context.coordinator.onFocusChange = onFocusChange
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.onCommit = onCommit
        context.coordinator.onFocusChange = onFocusChange
        if focusRequest != context.coordinator.lastFocusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            // Not during a SwiftUI update.
            DispatchQueue.main.async { [weak textView] in
                guard let textView else { return }
                textView.window?.makeFirstResponder(textView)
            }
        }
        let currentContent = textView.string.trimmingCharacters(in: .newlines)
        let newContent = text.trimmingCharacters(in: .newlines)
        // Text that changed outside the editor, such as from another Mac,
        // shows even while the editor has focus. It waits only while typed
        // text is waiting to be saved or a character is being composed, so
        // typing is never replaced.
        // Blank on both sides counts as the same: a space typed into an
        // empty transcript is saved as empty and must stay on screen.
        let bothBlank = currentContent.allSatisfy(\.isWhitespace) && newContent.allSatisfy(\.isWhitespace)
        if currentContent != newContent, !bothBlank,
           !context.coordinator.hasPendingEdit,
           !textView.hasMarkedText() {
            let selection = textView.selectedRange()
            applyText(text, to: textView)
            // Earlier typing's undo steps point into the old text, and undoing
            // them in the new text could garble it. The editor has its own
            // undo manager, so the title's undo history stays.
            textView.undoManager?.removeAllActions()
            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(
                location: min(selection.location, length),
                length: 0
            ))
            context.coordinator.resetHighlight()
        }
        context.coordinator.applyHighlight(
            highlightedSourceQuote,
            to: textView
        )
    }

    /// The transcript's text attributes. Every line is the system font's
    /// line tall, so Korean lines and empty lines match Latin ones.
    static var transcriptAttributes: [NSAttributedString.Key: Any] {
        let font = QuillTypeStyle.transcript.nsFont
        return [
            .font: font,
            .paragraphStyle: QuillTypeStyle.transcript.textViewParagraphStyle(
                lineHeight: NSLayoutManager().defaultLineHeight(for: font)
            ),
            .foregroundColor: NSColor.labelColor
        ]
    }

    private func applyText(_ text: String, to textView: NSTextView) {
        let attrs = Self.transcriptAttributes
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        textView.textStorage?.setAttributedString(attrStr)
        textView.typingAttributes = attrs
    }

    class Coordinator: NSObject, NSTextViewDelegate {
        var onCommit: ((String) -> Void)?
        var onFocusChange: ((Bool) -> Void)?
        var lastFocusRequest = 0
        private(set) var isFocused = false
        private var debounceTimer: Timer?
        private var pendingText: String?
        /// Typed text that hasn't been saved yet.
        var hasPendingEdit: Bool { debounceTimer?.isValid == true }
        private var lastHighlightedQuote: String?
        private var highlightedRange: NSRange?

        init(onCommit: ((String) -> Void)?) { self.onCommit = onCommit }

        func resetHighlight() {
            lastHighlightedQuote = nil
            highlightedRange = nil
        }

        func applyHighlight(
            _ quote: String?,
            to textView: NSTextView
        ) {
            guard quote != lastHighlightedQuote else { return }
            removeHighlight(from: textView)
            lastHighlightedQuote = quote
            guard let quote,
                  let range = MeetingSummarySourceLocator.range(
                    of: quote,
                    in: textView.string
                  ) else {
                return
            }

            let nsRange = NSRange(range, in: textView.string)
            textView.textStorage?.addAttribute(
                .backgroundColor,
                value: NSColor.systemYellow.withAlphaComponent(0.28),
                range: nsRange
            )
            highlightedRange = nsRange
            guard textView.enclosingScrollView?.frame.isEmpty == true else {
                scrollHighlightIntoView(nsRange, in: textView)
                return
            }
            // An editor opened at a quote has no size yet, so its lines break
            // elsewhere. Scroll once SwiftUI has laid it out.
            RunLoop.main.perform { [weak self, weak textView] in
                guard let self, let textView, self.highlightedRange == nsRange else { return }
                self.scrollHighlightIntoView(nsRange, in: textView)
            }
        }

        /// Scrolls the quote into view with room above it, so it never sits
        /// in the faded strip at the top of the transcript.
        private func scrollHighlightIntoView(_ range: NSRange, in textView: NSTextView) {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                textView.scrollRangeToVisible(range)
                return
            }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            rect.origin.x += textView.textContainerOrigin.x
            rect.origin.y += textView.textContainerOrigin.y
            textView.scrollToVisible(rect.insetBy(dx: 0, dy: -Self.highlightScrollMargin))
        }

        /// Room kept above and below a highlighted quote: more than the
        /// transcript's top fade.
        static let highlightScrollMargin: CGFloat = 32

        private func removeHighlight(from textView: NSTextView) {
            guard let highlightedRange,
                  NSMaxRange(highlightedRange)
                    <= (textView.textStorage?.length ?? 0) else {
                self.highlightedRange = nil
                return
            }
            textView.textStorage?.removeAttribute(
                .backgroundColor,
                range: highlightedRange
            )
            self.highlightedRange = nil
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            removeHighlight(from: textView)
            lastHighlightedQuote = nil
            debounceTimer?.invalidate()
            pendingText = textView.string
            let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
                self?.commitPendingEdit()
            }
            RunLoop.current.add(timer, forMode: .common)
            debounceTimer = timer
        }

        /// Saves typing still waiting, now.
        func commitPendingEdit() {
            debounceTimer?.invalidate()
            guard let text = pendingText else { return }
            pendingText = nil
            onCommit?(text.trimmingCharacters(in: .newlines))
        }

        /// The transcript keeps its own undo history, apart from the title's.
        private let transcriptUndoManager = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? {
            transcriptUndoManager
        }

        /// Called by the text view as it gains or loses first responder,
        /// which happens even when nothing was typed.
        func focusChanged(_ focused: Bool, in textView: NSTextView) {
            // Save typing still waiting first, so the caller sees the same
            // text as the note.
            isFocused = focused
            if !focused { commitPendingEdit() }
            // Not during the responder change itself.
            DispatchQueue.main.async { [weak self] in self?.onFocusChange?(focused) }
        }
    }
}

// MARK: - Shared Indicators

/// "Recording · 3:12", updated every second.
private struct RecordingElapsedTitle: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(verbatim: localizedCatalogFormat(
                "Recording · %@",
                RecordingElapsedFormat.string(from: startedAt, to: context.date)
            ))
            .monospacedDigit()
        }
    }
}

private struct AudioInputMenuOption {
    let id: String
    let name: String
    let isStaticQuillName: Bool
}

private struct AudioInputMenuConfiguration {
    let sources: [AudioInputMenuOption]
    let disabledSourceIDs: Set<String>
    let microphones: [AudioInputMenuOption]
    let selectedSourceID: String
    let selectedMicrophoneID: String
    let microphoneSelectionEnabled: Bool
    let accessibilityLabel: String
    let accessibilityValue: String
    let onSelectSource: (String) -> Void
    let onSelectMicrophone: (String) -> Void
}

private struct TranscriptionMenuOption {
    let id: String
    let title: String
    let isSelected: Bool
    let isEnabled: Bool
}

private struct TranscriptionMenuSection {
    let title: String
    let options: [TranscriptionMenuOption]
}

private struct TranscriptionMenuConfiguration {
    let off: TranscriptionMenuOption
    let sections: [TranscriptionMenuSection]
    let isEnabled: Bool
    let accessibilityLabel: String
    let accessibilityValue: String
    let onSelect: (String) -> Void
}

/// A transparent control over a custom pill that opens a native menu. The
/// pill is drawn in SwiftUI; this view makes the whole pill clickable and
/// gives it what a pop-up button has: a Tab stop when keyboard navigation
/// is on, a focus ring, Space/Return/Down Arrow to open, and a VoiceOver
/// pop-up button with a label and the current value.
class MenuButtonCatcherView: NSView {
    var isMenuEnabled = true
    var menuAccessibilityLabel = ""
    var menuAccessibilityValue = ""

    /// Subclasses build the menu each time it opens.
    func makeMenu() -> NSMenu? { nil }

    override var isFlipped: Bool { true }
    // Open the menu on the first click even when the window is in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { isMenuEnabled }
    override var canBecomeKeyView: Bool {
        isMenuEnabled && NSApp.isFullKeyboardAccessEnabled
    }

    override func mouseDown(with event: NSEvent) {
        showMenu()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49, 36, 76, 125: // Space, Return, Enter, Down Arrow
            showMenu()
        default:
            super.keyDown(with: event)
        }
    }

    private func showMenu() {
        guard isMenuEnabled, let menu = makeMenu() else { return }
        // Flipped view: y == bounds.height is the bottom edge, so the menu
        // drops just below the pill.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 2), in: self)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .popUpButton }
    override func accessibilityLabel() -> String? { menuAccessibilityLabel }
    override func accessibilityValue() -> Any? { menuAccessibilityValue }
    override func isAccessibilityEnabled() -> Bool { isMenuEnabled }

    override func accessibilityPerformPress() -> Bool {
        showMenu()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        showMenu()
        return true
    }
}

/// Transparent click target over the whole model pill that pops up a native
/// NSMenu of transcription choices, matching the source control beside it.
private struct TranscriptionMenuCatcher: NSViewRepresentable {
    let configuration: TranscriptionMenuConfiguration

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.configuration = configuration
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.configuration = configuration
    }

    final class CatcherView: MenuButtonCatcherView {
        var configuration: TranscriptionMenuConfiguration? {
            didSet {
                isMenuEnabled = configuration?.isEnabled ?? false
                menuAccessibilityLabel = configuration?.accessibilityLabel ?? ""
                menuAccessibilityValue = configuration?.accessibilityValue ?? ""
            }
        }

        override func makeMenu() -> NSMenu? {
            guard let configuration, configuration.isEnabled else { return nil }
            let menu = NSMenu()
            menu.autoenablesItems = false
            menu.addItem(makeItem(configuration.off))
            for section in configuration.sections where !section.options.isEmpty {
                menu.addItem(.separator())
                let header = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                for option in section.options {
                    menu.addItem(makeItem(option))
                }
            }
            return menu
        }

        private func makeItem(_ option: TranscriptionMenuOption) -> NSMenuItem {
            let item = NSMenuItem(
                title: option.title,
                action: #selector(pick(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = option.id
            item.state = option.isSelected ? .on : .off
            item.isEnabled = option.isEnabled
            return item
        }

        @objc private func pick(_ sender: NSMenuItem) {
            guard let id = sender.representedObject as? String else { return }
            configuration?.onSelect(id)
        }
    }
}

/// Transparent click target that pops up a native NSMenu of audio inputs.
/// Used so the Note Browser's chevron glyph is fully custom and the current
/// source and microphone show native checkmarks.
private struct InputMenuCatcher: NSViewRepresentable {
    let configuration: AudioInputMenuConfiguration

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.apply(configuration)
        return view
    }

    func updateNSView(_ nsView: CatcherView, context: Context) {
        nsView.apply(configuration)
    }

    final class CatcherView: MenuButtonCatcherView {
        private var configuration: AudioInputMenuConfiguration?

        func apply(_ configuration: AudioInputMenuConfiguration) {
            self.configuration = configuration
            menuAccessibilityLabel = configuration.accessibilityLabel
            menuAccessibilityValue = configuration.accessibilityValue
        }

        override func makeMenu() -> NSMenu? {
            guard let configuration else { return nil }
            let menu = NSMenu()
            // Honor our per-item isEnabled; otherwise AppKit auto-enables every
            // item whose target responds to the action, masking the disabled state.
            menu.autoenablesItems = false
            menu.addItem(sectionHeader("Audio Source"))
            for option in configuration.sources {
                let item = makeItem(
                    option,
                    selectedID: configuration.selectedSourceID,
                    action: #selector(pickSource(_:))
                )
                item.isEnabled = !configuration.disabledSourceIDs.contains(option.id)
                menu.addItem(item)
            }
            if !configuration.microphones.isEmpty {
                menu.addItem(.separator())
                menu.addItem(sectionHeader("Microphone"))
                for option in configuration.microphones {
                    let item = makeItem(
                        option,
                        selectedID: configuration.selectedMicrophoneID,
                        action: #selector(pickMicrophone(_:))
                    )
                    item.isEnabled = configuration.microphoneSelectionEnabled
                    menu.addItem(item)
                }
            }
            return menu
        }

        private func sectionHeader(_ title: String) -> NSMenuItem {
            let item = NSMenuItem(
                title: localizedCatalogString(title),
                action: nil,
                keyEquivalent: ""
            )
            item.isEnabled = false
            return item
        }

        private func makeItem(
            _ option: AudioInputMenuOption,
            selectedID: String,
            action: Selector
        ) -> NSMenuItem {
            let title = option.isStaticQuillName
                ? localizedCatalogString(option.name)
                : option.name
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = option.id
            item.state = AudioInputDevice.isSameInput(option.id, selectedID) ? .on : .off
            return item
        }

        @objc private func pickSource(_ sender: NSMenuItem) {
            guard let configuration,
                  let id = sender.representedObject as? String else { return }
            configuration.onSelectSource(id)
        }

        @objc private func pickMicrophone(_ sender: NSMenuItem) {
            guard let configuration,
                  let id = sender.representedObject as? String else { return }
            configuration.onSelectMicrophone(id)
        }
    }
}
