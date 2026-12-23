import Foundation

/// Google Drive sync's copy keys that both apps say alike (#1010). Each
/// app translates them with its own String Catalog; what names the device
/// ("Notes on this Mac stay") stays in each app.
public enum NoteSyncDriveCopy {
    public static let placeNameKey = "Google Drive"
    public static let turnOffTitleKey = "Turn off Google Drive sync?"
    public static let turnOffAndDeleteKey = "Turn Off and Delete from Google Drive"
    public static let deleteFailedTitleKey = "Couldn't delete from Google Drive"
    public static let accountUnconfirmedKey = "Quill couldn't confirm which Google account sync used, so nothing was deleted. Try again after sync runs again. Sync is still on."
    public static let stoppedBeforeFinishingKey = "Sync stopped before the delete finished, so some notes may still be in Google Drive. Sync is off."
    public static let alreadyTurningOffKey = "Sync was already turning off, so nothing was deleted from Google Drive. Sync is off."
    public static let audioLeftKey = "Some audio couldn't be deleted from Google Drive yet. Quill tries again when it opens and when you open this page."
    public static let audioLeftInOtherAccountKey = "Some audio is still in another Google account. Quill deletes it when you sign in to that account again."
    public static let storageFullKey = "Google Drive storage is full, so uploads are paused"
    public static let accountNeedsAttentionKey = "Google account needs attention"
    public static let optimizeStorageDetailKey = "Recordings you haven't used for a week are removed from this device and kept in Google Drive. You can download them again."
    public static let signInAndTurnOnKey = "Sign in with Google and Turn On"
    public static let signInFailedTitleKey = "Couldn't sign in to Google"
    public static let couldNotTurnOnKey = "Couldn't turn on Google Drive sync"
    public static let deletedElsewhereKey = "Google Drive data was deleted from another device, so sync stopped"
    public static let notesKeptSignInAgainKey = "Your notes weren't deleted. Turn sync on again and sign in to Google."

    public static let allKeys: [String] = [
        placeNameKey, turnOffTitleKey, turnOffAndDeleteKey, deleteFailedTitleKey, accountUnconfirmedKey,
        stoppedBeforeFinishingKey, alreadyTurningOffKey, audioLeftKey, audioLeftInOtherAccountKey,
        storageFullKey, accountNeedsAttentionKey, optimizeStorageDetailKey, signInAndTurnOnKey,
        signInFailedTitleKey, couldNotTurnOnKey, deletedElsewhereKey, notesKeptSignInAgainKey,
    ]
}

extension NoteSyncLine {
    /// The short status beside the place's name ("Google Drive · On hold"),
    /// where the line can wrap below it (2026-12-22): nil keeps the line's
    /// own text. Format keys take the line's counts.
    public var shortCopyKey: String? {
        switch self {
        case .uploading: "Uploading · %lld/%lld"
        case .offline: "On hold"
        case .storageFull: "Storage full"
        case .accountNeedsAttention: "Account needs attention"
        case .couldNotReachICloud: "Couldn't connect"
        case .couldNotSync: "Couldn't sync"
        case .notesFailed: "%lld notes didn't sync"
        case .upToDate, .waitingForWiFi: nil
        }
    }

    /// What moves below the short status in place of the line's own detail.
    public var shortDetailCopyKey: String? {
        self == .offline ? "Syncs again when you're online." : nil
    }

    public static let allShortCopyKeys = [
        "Uploading · %lld/%lld", "On hold", "Storage full", "Account needs attention", "Couldn't connect",
        "Couldn't sync", "%lld notes didn't sync", "Syncs again when you're online.",
    ]
}
