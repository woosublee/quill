import Foundation
import QuillUserIssueCore

/// A notice above a note's transcript, the same on the Mac and the iPhone
/// (#697): which notices show, in what order, how the "+N" group folds,
/// and their copy keys. Each app decides the inputs (the post-processing
/// record, the dismissals it keeps, whether work runs), what the warning
/// says (from its issue record), and what the buttons do.
public enum NoteTranscriptNotice: String, CaseIterable, Equatable, Sendable {
    /// Only one voice was found, so the transcript has no speakers (#190).
    case singleSpeaker
    /// The speakers couldn't be found. The app may know a closer detail,
    /// such as why the model's download failed.
    case speakersFailed
    /// Finding the speakers stopped because the person left the app, which
    /// the system allows only for a while (the iPhone).
    case speakersInterrupted
    /// A retranscription gave the same text as the current transcript.
    case sameAsCurrent
    /// Cleanup had nothing to change, so the original transcript shows.
    case nothingToCleanUp
    /// Cleanup ended with a warning (its issue record says which).
    case warning
    /// A retranscription failed and the current transcript stayed
    /// (`NoteRetranscriptionFailure`). It draws as a warning banner whose
    /// detail is the failure's cause.
    case retranscriptionFailed

    /// What the note's post-processing record says, before dismissals.
    public enum PostProcessing: Equatable, Sendable {
        case nothingToCleanUp
        case warning
    }

    /// The banner's symbol, or nil for a warning, which draws as
    /// its issue record's banner (icon and tint by severity).
    public var systemImage: String? {
        switch self {
        case .sameAsCurrent, .nothingToCleanUp, .singleSpeaker: return "info.circle"
        case .speakersFailed, .speakersInterrupted: return "exclamationmark.triangle.fill"
        case .warning, .retranscriptionFailed: return nil
        }
    }

    /// The banner title's copy key, or nil for a warning, whose title comes
    /// from its issue record.
    public var titleKey: String? {
        switch self {
        case .sameAsCurrent: return "The new transcript is the same as the current one."
        case .nothingToCleanUp: return "Nothing to clean up; showing the original transcript."
        case .warning: return nil
        case .retranscriptionFailed: return NoteRetranscriptionFailure.titleKey
        case .singleSpeaker: return "Only one voice was found"
        case .speakersFailed: return "Couldn't find the speakers"
        case .speakersInterrupted: return "Finding the speakers stopped"
        }
    }

    /// The banner detail's copy key, or nil when there is none ("Nothing to
    /// clean up") or it comes from the issue record (a warning).
    public var detailKey: String? {
        switch self {
        case .sameAsCurrent: return "The transcript text didn't change."
        case .nothingToCleanUp, .warning: return nil
        case .retranscriptionFailed: return NoteRetranscriptionFailure.unchangedKey
        case .singleSpeaker: return "The transcript has no speaker labels."
        case .speakersFailed: return "The transcript hasn't changed."
        case .speakersInterrupted: return "It stopped because you left Quill. Keep Quill open and try again."
        }
    }

    /// Every copy key the notices use, for catalog checks.
    public static var allCopyKeys: [String] {
        allCases.flatMap { [$0.titleKey, $0.detailKey].compactMap { $0 } }
    }
}

/// The transcript's notices for one note, and how they fold.
public struct NoteTranscriptNoticeGroup: Equatable, Sendable {
    /// Every notice that shows, the leading one first.
    public let notices: [NoteTranscriptNotice]

    /// - Parameters:
    ///   - showsSameAsCurrent: The same-result marker matches the
    ///     displayed transcript.
    ///   - postProcessing: What the current transcript's post-processing
    ///     record says, if anything.
    ///   - isDisplayedTranscriptBlank: The transcript shown is empty or only
    ///     whitespace. "Nothing to clean up" points at the original
    ///     transcript, so it doesn't show over a blank one.
    ///   - isNothingToCleanUpDismissed: Dismissed on any device, or on this
    ///     device before the dismissal synced.
    ///   - isWarningDismissed: Dismissed while the note keeps this status
    ///     (#745), or on this device before the dismissal synced. Dismissing
    ///     the warning hides "Nothing to clean up" too (the Mac's rule).
    ///   - isWorkRunning: A retranscription or a cleanup runs for the note.
    ///     The notices describe the transcript being replaced, so none show
    ///     until the work ends.
    ///   - showsRetranscriptionFailure: The last retranscription failed and
    ///     the current transcript stayed (`NoteRetranscriptionFailure`), and
    ///     it isn't dismissed. It shows after the same-result notice and
    ///     before the post-processing one.
    ///   - speakers: What finding the speakers ended with, not dismissed. It
    ///     answers a button just pressed, so it leads.
    public init(
        showsSameAsCurrent: Bool,
        postProcessing: NoteTranscriptNotice.PostProcessing?,
        isDisplayedTranscriptBlank: Bool,
        isNothingToCleanUpDismissed: Bool,
        isWarningDismissed: Bool,
        isWorkRunning: Bool,
        showsRetranscriptionFailure: Bool = false,
        speakers: NoteTranscriptNotice? = nil
    ) {
        guard !isWorkRunning else {
            notices = []
            return
        }
        var notices: [NoteTranscriptNotice] = []
        if let speakers { notices.append(speakers) }
        if showsSameAsCurrent { notices.append(.sameAsCurrent) }
        if showsRetranscriptionFailure { notices.append(.retranscriptionFailed) }
        switch postProcessing {
        case .nothingToCleanUp:
            if !isDisplayedTranscriptBlank, !isNothingToCleanUpDismissed, !isWarningDismissed {
                notices.append(.nothingToCleanUp)
            }
        case .warning:
            if !isWarningDismissed { notices.append(.warning) }
        case nil:
            break
        }
        self.notices = notices
    }

    /// Several notices fold behind "+N" on the leading one, like the
    /// Summary tab's notices, so the transcript keeps one banner line.
    public var folds: Bool {
        notices.count > 1
    }

    /// The "+N" count on the leading notice, or nil when nothing folds.
    public var hiddenCount: Int? {
        folds ? notices.count - 1 : nil
    }

    /// The notices to draw.
    public func shown(isExpanded: Bool) -> [NoteTranscriptNotice] {
        folds && !isExpanded ? Array(notices.prefix(1)) : notices
    }
}

/// A failed retranscription, alike on the Mac and the iPhone (quill-universal-private#429).
/// The Mac stores a failed retry as an issue in the note's
/// `postProcessingStatus`, marked with the `transcriptionRetry` operation,
/// and keeps the transcript; that status syncs. A note whose status holds
/// such an issue over a transcript that isn't blank is a retranscription
/// that failed (a failed first transcription has no transcript, and other
/// errors a status can hold, such as a failed context capture, aren't
/// marked). The banner reads "Retranscription failed", its detail is the
/// issue's cause and that the transcript is unchanged, and it opens
/// provider settings when the shared rule sends the issue there. Each app
/// translates the keys and runs the button.
public enum NoteRetranscriptionFailure {
    public static let titleKey = "Retranscription failed"
    public static let unchangedKey = "The current transcript is unchanged."

    /// The failure a stored status describes over `transcript`, or nil when
    /// it isn't one: no issue, an issue from something else, or a blank
    /// transcript.
    public static func issue(
        postProcessingStatus: String,
        transcript: String
    ) -> QuillUserIssueRecord? {
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let record = NoteMachineStatus.userIssueRecord(postProcessingStatus: postProcessingStatus),
              record.context.operation == .transcriptionRetry else { return nil }
        return record
    }

    /// The banner offers Open Provider Settings for this failure (a rejected
    /// key, a used-up quota, a provider set up wrong); otherwise it has no
    /// button and the toolbar's ↻ retries.
    public static func opensProviderSettings(_ issue: QuillUserIssueRecord) -> Bool {
        issue.recoveryAction == .openProviderSettings
    }
}
