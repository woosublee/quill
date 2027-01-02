/// The tabs of the quick model panel: the Mac's popover under the Note
/// Browser's model button and the iPhone's model sheet. Each turns one
/// feature on or off and shows its models, on the settings Settings › Models
/// edits. Each app translates the keys with its own String Catalog, lists and
/// downloads the models itself, and keeps deleting, fallbacks, and vocabulary
/// in Settings.
public enum ModelFeatureTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case transcription
    case postProcessing
    case meetingSummary
    /// One model, nothing to choose: the switch and its download.
    case speakers

    public var id: String { rawValue }

    /// The tabs in order. A device that can't find speakers gets no tab for it.
    public static func available(supportsSpeakers: Bool) -> [ModelFeatureTab] {
        allCases.filter { $0 != .speakers || supportsSpeakers }
    }

    public var titleKey: String {
        switch self {
        case .transcription: return "Transcription"
        case .postProcessing: return "Post-processing"
        case .meetingSummary: return "Summary"
        case .speakers: return "Speakers"
        }
    }

    /// What the button that opens the panel says instead of a transcription
    /// model while transcription is off: recordings are still made.
    public static let transcriptionOffKey = "Record only"

    /// The tab itself, where four titles share a phone's width.
    public var tabTitleKey: String {
        self == .postProcessing ? "Cleanup" : titleKey
    }

    public var descriptionKey: String {
        switch self {
        case .transcription:
            return "Choose or download a model that turns recordings into text."
        case .postProcessing:
            return "Clean up wording, formatting, and language."
        case .meetingSummary:
            return "Create a reviewable summary from completed transcripts."
        case .speakers:
            return "Listens to a recording and labels who said what."
        }
    }

    /// What to say about the switch right now, or nil when it needs nothing
    /// said. `needsModelChoice` is a switch turned on without a model that can
    /// run. `isLocked` is for an app that keeps the tab from changing while
    /// its feature is in use.
    public func noteKey(
        isOn: Bool,
        needsModelChoice: Bool,
        isTranscriptionOn: Bool,
        isLocked: Bool = false
    ) -> String? {
        if isLocked { return "Can't be changed while recording or transcribing." }
        if needsModelChoice { return "Choose a model to turn this on." }
        if self == .postProcessing, isOn, !isTranscriptionOn {
            return "Applies to recordings when Transcription is enabled."
        }
        return nil
    }
}
