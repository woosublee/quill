import Foundation

/// Whether sync can turn on in another place than the last one, for both
/// apps' settings (#1010). Audio a Turn Off and Delete left is deleted
/// again in the place it was left in, which is the last place as long as
/// the place can't change while it is left; and recordings only in the
/// last place would be lost by moving.
public enum NoteSyncPlaceMove {
    public enum Blocked: Equatable, Sendable {
        /// Audio a Turn Off and Delete left couldn't be deleted yet.
        case audioLeft
        /// Note history can't be read, so what is only in the last place
        /// can't be counted.
        case cannotCheck
        /// Some recordings are only in the last place.
        case recordingsOnlyInPlace
    }

    /// Why `chosen` can't be turned on yet, with `last` the place sync ran
    /// in or was last chosen; nil when it can. Audio left only in another
    /// account waits for that account, which may never sign in again here:
    /// it doesn't hold the place. `recordingsOnlyInLast` is nil when it
    /// can't be read.
    public static func blocked(
        moving last: NoteSyncDestination,
        to chosen: NoteSyncDestination,
        audioLeft: Bool,
        audioLeftOnlyInOtherAccounts: Bool,
        recordingsOnlyInLast: Int?
    ) -> Blocked? {
        guard chosen != last else { return nil }
        if audioLeft && !audioLeftOnlyInOtherAccounts { return .audioLeft }
        guard let recordingsOnlyInLast else { return .cannotCheck }
        return recordingsOnlyInLast > 0 ? .recordingsOnlyInPlace : nil
    }

    /// The reason's copy key; `last` is the place it names.
    public static func copyKey(_ blocked: Blocked, last: NoteSyncDestination) -> String {
        switch (blocked, last) {
        case (.audioLeft, .googleDrive):
            "Some recordings couldn't be deleted from Google Drive yet, and Quill keeps trying. Choose Google Drive until they're gone."
        case (.audioLeft, .iCloud):
            "Some recordings couldn't be deleted from iCloud yet, and Quill keeps trying. Choose iCloud until they're gone."
        case (.cannotCheck, .googleDrive):
            "Note history can't be opened, so Quill can't check which recordings are only in Google Drive. Choose Google Drive for now."
        case (.cannotCheck, .iCloud):
            "Note history can't be opened, so Quill can't check which recordings are only in iCloud. Choose iCloud for now."
        case (.recordingsOnlyInPlace, .googleDrive):
            "Some recordings are only in Google Drive, not on this device. To move, turn sync on with Google Drive, then turn it off with Download, Then Turn Off."
        case (.recordingsOnlyInPlace, .iCloud):
            "Some recordings are only in iCloud, not on this device. To move, turn sync on with iCloud, then turn it off with Download, Then Turn Off."
        }
    }

    /// Every key `copyKey` gives, for the apps' catalog checks.
    public static let allCopyKeys: [String] = [Blocked.audioLeft, .cannotCheck, .recordingsOnlyInPlace].flatMap { blocked in
        NoteSyncDestination.allCases.map { copyKey(blocked, last: $0) }
    }
}
