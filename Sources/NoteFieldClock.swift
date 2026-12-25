import Foundation
import QuillNoteSyncCore

/// Field clocks for this Mac's notes. The clock itself and its groups are in
/// QuillNoteSyncCore, shared with the iPhone app.
extension NoteFieldClock {
    /// The person edited the transcript after it was made. Transcribing or
    /// cleaning up changes the original or the status with the text, at the
    /// same time; an edit, here or on another device, changes the text alone.
    var transcriptWasEditedByHand: Bool {
        guard let edited = stamp(for: .editedTranscript) else { return false }
        return [.status, .rawTranscript].allSatisfy { (stamp(for: $0) ?? .distantPast) < edited }
    }

    /// The groups whose values differ. `deletion` is never reported: only
    /// `PipelineHistoryStore.setDeletedAt(_:id:)` changes it.
    static func changedGroups(
        from old: PipelineHistoryItem,
        to new: PipelineHistoryItem
    ) -> Set<NoteFieldGroup> {
        Set(NoteFieldGroup.allCases.filter {
            $0 != .deletion && signature(of: $0, in: old) != signature(of: $0, in: new)
        })
    }

    /// The clock to save with `current`. A new note stamps every group now.
    /// A note saved before clocks existed starts from its own timestamp.
    static func stamped(
        previous: PipelineHistoryItem?,
        current: PipelineHistoryItem,
        existing: NoteFieldClock?,
        now: Date
    ) -> NoteFieldClock {
        guard let previous else { return uniform(now) }
        var clock = existing ?? uniform(previous.timestamp)
        for group in changedGroups(from: previous, to: current) {
            clock = clock.setting(group, to: now)
        }
        return clock
    }

    private static func signature(
        of group: NoteFieldGroup,
        in item: PipelineHistoryItem
    ) -> [String?] {
        switch group {
        case .title:
            return [item.customTitle]
        case .rawTranscript:
            return [item.rawTranscript, item.transcriptFileName]
        case .editedTranscript:
            return [item.postProcessedTranscript]
        case .summary:
            return [
                item.meetingSummaryJSON?.base64EncodedString(),
                json(item.meetingSummaryAttempt)
            ]
        case .calendar:
            return [json(item.calendarMatch)]
        case .recordingTime:
            return [
                date(item.timestamp),
                item.recordingStartedAt.map(date),
                item.recordingEndedAt.map(date)
            ]
        case .language:
            return [
                item.transcriptionLanguageCode,
                item.spokenLanguageCode,
                item.spokenLanguageResolution?.rawValue
            ]
        case .status:
            return [
                item.intent.rawValue,
                item.postProcessingStatus,
                item.aiProcessingOutcome,
                item.localTranscriptionModelID,
                String(item.usedLocalTranscription),
                String(item.usedPostProcessing)
            ]
        case .audio:
            return [item.audioFileName]
        case .notices, .unchangedRetranscription, .unchangedSummaryRegeneration, .speakers:
            // Not on the item; the store stamps them (`dismissNotice`,
            // `setUnchangedRetranscription`, `speakersChanged`).
            return []
        case .deletion:
            return []
        }
    }

    private static func date(_ value: Date) -> String {
        String(value.timeIntervalSince1970)
    }

    private static func json<T: Encodable>(_ value: T?) -> String? {
        guard let value else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
