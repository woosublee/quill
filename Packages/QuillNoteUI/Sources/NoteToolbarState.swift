import Foundation

// The note toolbar's states (#690), the same on the Mac and the iPhone.
// Each app maps what it knows about a note to `NoteToolbarInput`, and
// `NoteFloatingToolbar` draws the result. Nothing here runs work.

/// The tab the toolbar sits under.
public enum NoteToolbarTab: Equatable, Sendable {
    case transcript
    case summary
}

/// The transcription work running for the note.
public enum NoteToolbarWork: Equatable, CaseIterable, Sendable {
    case none
    case waitingToTranscribe
    /// A first transcription.
    case transcribing
    case retranscribing
    case cancelling
    /// The transcript waits for the cleanup model (the iPhone); it can be
    /// cancelled like post-processing.
    case waitingToPostProcess
    /// Cleaning up the transcript (on the Mac, also while it waits).
    case postProcessing

    /// Any transcription work, including cancelling and post-processing.
    public var isRunning: Bool { self != .none }
}

/// The transcript tab's own action while no work runs.
public enum NoteToolbarTranscriptAction: Equatable, Sendable {
    /// A note with audio and no transcript (failed, or audio only).
    case transcribe
    case retry
    case retranscribe
    /// No transcription model is set up yet (the iPhone's ⚙︎).
    case openModelSetup
}

/// What the first slot does when pressed.
public enum NoteToolbarFirstAction: Equatable, CaseIterable, Sendable {
    case transcribe
    case retry
    case retranscribe
    case openModelSetup
    /// The summary tab's ↻ (regenerate, or retry after a failed attempt).
    case runSummary
    case cancelTranscription
    case cancelRetranscription
    case cancelPostProcessing
    case cancelSummary
    /// Stops finding the note's speakers (#190, the Mac).
    case cancelSpeakerLabels

    public var isCancel: Bool {
        switch self {
        case .cancelTranscription, .cancelRetranscription, .cancelPostProcessing, .cancelSummary,
             .cancelSpeakerLabels: true
        case .transcribe, .retry, .retranscribe, .openModelSetup, .runSummary: false
        }
    }
}

/// What each app knows about the note, before the #690 rules apply.
public struct NoteToolbarInput: Equatable, Sendable {
    public var tab: NoteToolbarTab
    public var work: NoteToolbarWork
    /// The app can stop the running work from the toolbar. Without it, the
    /// first slot shows progress instead of ✕.
    public var canCancelWork: Bool
    /// The transcript tab's action while no work runs, or nil for none.
    public var transcriptAction: NoteToolbarTranscriptAction?
    /// The transcript action can run now. False while the note's audio is
    /// on its way (still uploading from the device that recorded it): the
    /// action keeps its slot, dimmed, instead of disappearing (#771).
    public var canRunTranscriptAction: Bool
    /// The note has a summary tab (a summary, or a failed attempt).
    public var hasSummaryTab: Bool
    public var isMakingSummary: Bool
    /// The summary tab's ↻ could run now, before the transcription-work and
    /// blocked rules apply (`NoteToolbarSummaryInput` has already checked the
    /// transcript, the app's availability, and a summary being made).
    public var canRunSummary: Bool
    /// The summary is being compared with a candidate or edited, so ↻
    /// would replace what the person is working on.
    public var isSummaryActionBlocked: Bool
    /// The transcript tab's ✨ when the note has no summary tab: nil when
    /// there's nothing to summarize, else whether it can run now. A note
    /// without a transcript keeps ✨ dimmed whatever this says. Both apps fill
    /// the summary fields from `NoteToolbarSummaryInput` (#782).
    public var canCreateSummary: Bool?
    /// The transcript tab's speaker button (#190), which follows ✨'s rule:
    /// nil when the app has none, else
    /// whether it can run now, before the work rules apply.
    public var canLabelSpeakers: Bool? = nil
    /// The note has speakers: the speaker button opens their menu instead.
    public var hasSpeakers = false
    /// The note's speakers are being found.
    public var isLabellingSpeakers = false
    /// The transcript has text to copy: a cleared transcript, or one of only
    /// spaces and line breaks, has none (decision t3). Both apps fill it
    /// from `hasCopyableText(_:)`.
    public var hasTranscriptToCopy: Bool
    public var hasSummaryToCopy: Bool
    public var hasFilesToSave: Bool
    public var canDelete: Bool

    public init(
        tab: NoteToolbarTab,
        work: NoteToolbarWork = .none,
        canCancelWork: Bool = false,
        transcriptAction: NoteToolbarTranscriptAction? = nil,
        canRunTranscriptAction: Bool = true,
        hasSummaryTab: Bool = false,
        isMakingSummary: Bool = false,
        canRunSummary: Bool = false,
        isSummaryActionBlocked: Bool = false,
        canCreateSummary: Bool? = nil,
        hasTranscriptToCopy: Bool = false,
        hasSummaryToCopy: Bool = false,
        hasFilesToSave: Bool = false,
        canDelete: Bool = true
    ) {
        self.tab = tab
        self.work = work
        self.canCancelWork = canCancelWork
        self.transcriptAction = transcriptAction
        self.canRunTranscriptAction = canRunTranscriptAction
        self.hasSummaryTab = hasSummaryTab
        self.isMakingSummary = isMakingSummary
        self.canRunSummary = canRunSummary
        self.isSummaryActionBlocked = isSummaryActionBlocked
        self.canCreateSummary = canCreateSummary
        self.hasTranscriptToCopy = hasTranscriptToCopy
        self.hasSummaryToCopy = hasSummaryToCopy
        self.hasFilesToSave = hasFilesToSave
        self.canDelete = canDelete
    }
}

extension NoteToolbarInput {
    /// Whether `text` has something to copy: only spaces or line breaks
    /// count as nothing, the same as an empty transcript (decision e7).
    public static func hasCopyableText(_ text: String?) -> Bool {
        text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}

/// The toolbar's slots: `[first] | Copy · Save · (✨) | Delete`. A disabled
/// button keeps its slot, dimmed; only the first slot and ✨ can be absent.
public struct NoteToolbarState: Equatable, Sendable {
    public enum FirstSlot: Equatable, Sendable {
        case none
        /// Work that can't be pressed (cancelling, or no cancel path).
        case progress
        case button(NoteToolbarFirstAction, isEnabled: Bool)
    }

    public enum CreateSummarySlot: Equatable, Sendable {
        case none
        case button(isEnabled: Bool)
    }

    /// The speaker button, after ✨ on the transcript tab.
    public enum SpeakerLabelsSlot: Equatable, Sendable {
        case none
        /// Finds the speakers.
        case button(isEnabled: Bool)
        /// The note has speakers: edit, find again, hide, or delete them.
        case menu(isEnabled: Bool)
    }

    public var firstSlot: FirstSlot
    public var isCopyEnabled: Bool
    public var isSaveEnabled: Bool
    public var createSummary: CreateSummarySlot
    public var speakerLabels: SpeakerLabelsSlot
    public var isDeleteEnabled: Bool

    public init(
        firstSlot: FirstSlot,
        isCopyEnabled: Bool,
        isSaveEnabled: Bool,
        createSummary: CreateSummarySlot,
        speakerLabels: SpeakerLabelsSlot = .none,
        isDeleteEnabled: Bool
    ) {
        self.firstSlot = firstSlot
        self.isCopyEnabled = isCopyEnabled
        self.isSaveEnabled = isSaveEnabled
        self.createSummary = createSummary
        self.speakerLabels = speakerLabels
        self.isDeleteEnabled = isDeleteEnabled
    }

    /// The toolbar hides only while recording (the recorder panel takes its
    /// place), while comparing candidates (the choice bar does), and while
    /// editing the transcript or summary with the on-screen keyboard up
    /// (2026-11-08 decision t4). An iPad with a hardware keyboard and the
    /// Mac keep it while editing.
    public static func isHidden(
        isRecording: Bool,
        isComparingCandidates: Bool,
        isEditing: Bool = false,
        isSoftwareKeyboardVisible: Bool = false
    ) -> Bool {
        isRecording || isComparingCandidates || (isEditing && isSoftwareKeyboardVisible)
    }

    /// The #690 table.
    public static func make(_ input: NoteToolbarInput) -> Self {
        let work = input.work
        let isAnyWork = work.isRunning || input.isMakingSummary || input.isLabellingSpeakers
        // Save and Delete open the same picker from either tab: off during
        // any work.
        let isSaveEnabled = input.hasFilesToSave && !isAnyWork
        let isDeleteEnabled = input.canDelete && !isAnyWork

        switch input.tab {
        case .transcript:
            return Self(
                firstSlot: transcriptFirstSlot(input),
                // Copy is off while the open tab's content is changing.
                isCopyEnabled: input.hasTranscriptToCopy && !work.isRunning,
                isSaveEnabled: isSaveEnabled,
                createSummary: createSummarySlot(input),
                speakerLabels: input.hasSpeakers
                    ? .menu(isEnabled: !isAnyWork)
                    : input.canLabelSpeakers.map {
                        .button(isEnabled: $0 && input.hasTranscriptToCopy && !isAnyWork)
                    } ?? .none,
                isDeleteEnabled: isDeleteEnabled
            )
        case .summary:
            let firstSlot: FirstSlot = input.isMakingSummary
                ? .button(.cancelSummary, isEnabled: true)
                : .button(
                    .runSummary,
                    isEnabled: input.canRunSummary && !work.isRunning && !input.isSummaryActionBlocked
                        && !input.isLabellingSpeakers
                )
            return Self(
                firstSlot: firstSlot,
                isCopyEnabled: input.hasSummaryToCopy && !input.isMakingSummary,
                isSaveEnabled: isSaveEnabled,
                createSummary: .none,
                isDeleteEnabled: isDeleteEnabled
            )
        }
    }

    private static func transcriptFirstSlot(_ input: NoteToolbarInput) -> FirstSlot {
        let cancel: NoteToolbarFirstAction
        switch input.work {
        case .cancelling:
            return .progress
        case .waitingToTranscribe, .transcribing:
            cancel = .cancelTranscription
        case .retranscribing:
            cancel = .cancelRetranscription
        case .waitingToPostProcess, .postProcessing:
            cancel = .cancelPostProcessing
        case .none:
            if input.isLabellingSpeakers { return .button(.cancelSpeakerLabels, isEnabled: true) }
            guard let action = input.transcriptAction else { return .none }
            let firstAction: NoteToolbarFirstAction = switch action {
            case .transcribe: .transcribe
            case .retry: .retry
            case .retranscribe: .retranscribe
            case .openModelSetup: .openModelSetup
            }
            // While a summary is being made, nothing but its Cancel runs, and
            // a note whose audio hasn't arrived can't transcribe yet (#771).
            // Model setup only opens Settings, so it stays on.
            if firstAction == .openModelSetup { return .button(firstAction, isEnabled: true) }
            return .button(firstAction, isEnabled: input.canRunTranscriptAction && !input.isMakingSummary)
        }
        return input.canCancelWork ? .button(cancel, isEnabled: true) : .progress
    }

    private static func createSummarySlot(_ input: NoteToolbarInput) -> CreateSummarySlot {
        // A note with a summary tab makes it there; while one is being made,
        // the summary tab opens.
        guard !input.hasSummaryTab, !input.isMakingSummary else { return .none }
        // A note without a summary keeps ✨ in its slot, dimmed, until
        // transcription and post-processing have both finished.
        if input.work.isRunning || input.isLabellingSpeakers { return .button(isEnabled: false) }
        // A note with no transcript yet (audio only, still to be transcribed,
        // or a Mac note on the iPhone whose action is ↻) keeps ✨ in its
        // slot, dimmed, on both apps: there's nothing to summarize yet
        // (2026-11-02 decision, replacing the 2026-10-28 rule that hid it).
        // A failed note whose action is Retry keeps ✨ the same way, as on
        // the Mac.
        if input.transcriptAction == .transcribe || input.transcriptAction == .openModelSetup {
            guard input.hasTranscriptToCopy else { return .button(isEnabled: false) }
            return .button(isEnabled: input.canCreateSummary ?? false)
        }
        if let canCreate = input.canCreateSummary { return .button(isEnabled: canCreate) }
        return input.hasTranscriptToCopy ? .none : .button(isEnabled: false)
    }
}
