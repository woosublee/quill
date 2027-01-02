import Foundation

// How speakers read and what can be done with them, the same on the Mac and
// the iPhone (#190). Each app translates the keys with its own String Catalog
// and runs the commands.

extension NoteSpeakerLabels {
    public static let numberedSpeakerKey = "Speaker %lld"
    public static let unknownSpeakerKey = "Unknown speaker"

    /// A speaker's name, or their number until they have one.
    public static func name(of speaker: Speaker?, localize: (String) -> String) -> String {
        guard let speaker else { return localize(unknownSpeakerKey) }
        return speaker.name ?? String(format: localize(numberedSpeakerKey), Int64(speaker.id))
    }
}

/// The colors a speaker can have, in the order of the design tokens
/// `speaker-1` and on.
public enum NoteSpeakerColor {
    public static let nameKeys = [
        "Blue", "Orange", "Purple", "Green", "Pink", "Teal", "Brown", "Indigo", "Red", "Olive", "Slate", "Magenta",
    ]
    public static var count: Int { nameKeys.count }
}

/// The speaker button's menu once a note has speakers.
public enum NoteSpeakerCommand: String, CaseIterable, Sendable {
    case edit, findAgain, hide, show, delete

    public var titleKey: String {
        switch self {
        case .edit: return "Edit Speakers…"
        case .findAgain: return "Find Speakers Again…"
        case .hide: return "Hide Speakers"
        case .show: return "Show Speakers"
        case .delete: return "Delete Speakers…"
        }
    }

    /// In groups, with a line between them. `canFind` is false on a device
    /// that only shows and corrects speakers found elsewhere.
    public static func menu(isHidden: Bool, canFind: Bool = true) -> [[NoteSpeakerCommand]] {
        [canFind ? [.edit, .findAgain] : [.edit], [isHidden ? .show : .hide, .delete]]
    }

    /// Why Edit can't be chosen, as a copy key. `isFitting`: the labels are
    /// being moved to a transcript that just changed.
    public static func editUnavailableKey(isHidden: Bool, hasLabelsShown: Bool, isFitting: Bool) -> String? {
        if isHidden { return "Show the speakers first." }
        if hasLabelsShown { return nil }
        return isFitting
            ? NoteSpeakersUnavailable.workRunning.reasonKey : "The transcript changed too much. Find the speakers again."
    }
}

/// What asks before it replaces or deletes the person's own corrections.
public enum NoteSpeakerConfirmation: String, CaseIterable, Sendable {
    case findAgain, delete

    public var titleKey: String {
        switch self {
        case .findAgain: return "Find the speakers again?"
        case .delete: return "Delete the speakers?"
        }
    }

    /// Speakers sync, so deleting them while sync is on deletes them
    /// everywhere.
    public func messageKey(isSyncing: Bool) -> String {
        switch self {
        case .findAgain: return "The names and corrections you made are replaced. The transcript stays the same."
        case .delete where isSyncing:
            return "The names and corrections you made are deleted on all your devices. The transcript stays the same, and you can find the speakers again."
        case .delete: return "The names and corrections you made are deleted. The transcript stays the same, and you can find the speakers again."
        }
    }

    public var confirmKey: String {
        switch self {
        case .findAgain: return "Find Again"
        case .delete: return "Delete"
        }
    }
}

/// Why a note's speakers can't be found now.
public enum NoteSpeakersUnavailable: String, CaseIterable, Sendable {
    /// Each app says what it needs.
    case device
    case noTranscript
    case workRunning
    case language
    /// The app may know a closer reason, such as a recording still uploading.
    case noRecording

    public var reasonKey: String? {
        switch self {
        case .device: return nil
        case .noTranscript: return "Speakers need a transcript first."
        case .workRunning: return "Wait for the current work to finish."
        case .language: return "Speakers can't be found in this language yet."
        case .noRecording: return "There's no recording to find speakers in."
        }
    }

    public static func reason(
        isSupported: Bool, hasTranscript: Bool, isWorkRunning: Bool, supportsLanguage: Bool, hasRecording: Bool
    ) -> NoteSpeakersUnavailable? {
        if !isSupported { return .device }
        if !hasTranscript { return .noTranscript }
        if isWorkRunning { return .workRunning }
        if !supportsLanguage { return .language }
        return hasRecording ? nil : .noRecording
    }
}

/// Every copy key above, for each app's catalog check.
public enum NoteSpeakerCopy {
    public static var allKeys: [String] {
        [NoteSpeakerLabels.numberedSpeakerKey, NoteSpeakerLabels.unknownSpeakerKey]
            + NoteSpeakerColor.nameKeys
            + NoteSpeakerCommand.allCases.map(\.titleKey)
            + [true, false].compactMap {
                NoteSpeakerCommand.editUnavailableKey(isHidden: $0, hasLabelsShown: false, isFitting: false)
            }
            + NoteSpeakerConfirmation.allCases.flatMap {
                [$0.titleKey, $0.messageKey(isSyncing: false), $0.messageKey(isSyncing: true), $0.confirmKey]
            }
            + NoteSpeakersUnavailable.allCases.compactMap(\.reasonKey)
    }
}
