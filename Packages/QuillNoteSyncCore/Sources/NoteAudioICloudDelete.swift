import Foundation

/// The recordings that are only in iCloud, counted for the prompt.
public struct NoteAudioICloudOnlySummary: Equatable, Sendable {
    public let count: Int
    /// The markers' byte counts added up. A negative count adds 0; the sum
    /// stops at Int64.max instead of overflowing.
    public let bytes: Int64

    public init(markerBytes: [Int64]) {
        count = markerBytes.count
        var total: Int64 = 0
        for value in markerBytes {
            let (sum, overflow) = total.addingReportingOverflow(max(0, value))
            total = overflow ? Int64.max : sum
        }
        bytes = total
    }
}

public enum NoteAudioICloudDeletePolicy {
    /// Room a download needs beyond the recording itself: two copies of one
    /// part in flight (CloudKit's and the downloader's).
    public static let workingRoom: Int64 = 2 * NoteAudioParts.partSize

    public enum Space: Equatable, Sendable {
        case enough
        /// How many more bytes must be free.
        case short(by: Int64)
    }

    /// `neededBytes + workingRoom` against `freeBytes`. Free space that
    /// can't be read (nil) is `.enough`: a download that runs out of room
    /// fails, and a failed download deletes nothing.
    public static func space(neededBytes: Int64, freeBytes: Int64?) -> Space {
        guard let freeBytes else { return .enough }
        let (required, overflow) = max(0, neededBytes).addingReportingOverflow(workingRoom)
        let total = overflow ? Int64.max : required
        let free = max(0, freeBytes)
        return free >= total ? .enough : .short(by: total - free)
    }

    /// "1.2 GB", "340 MB": file-style units, zero as a number, in `locale`.
    public static func sizeText(bytes: Int64, locale: Locale) -> String {
        bytes.formatted(
            .byteCount(style: .file, allowedUnits: .all, spellsOutZero: false, includesActualByteCount: false)
                .locale(locale)
        )
    }
}

public enum NoteAudioICloudDeleteCopy {
    /// One argument: the size text.
    public static let titleOneFormatKey = "1 recording (about %@) is only in iCloud"
    /// Two arguments: the count, then the size text.
    public static let titleManyFormatKey = "%lld recordings (about %@) are only in iCloud"
    public static func titleFormatKey(count: Int) -> String {
        count == 1 ? titleOneFormatKey : titleManyFormatKey
    }
    public static let messageKey = "After they're deleted from iCloud, this device can't get them. Download them first to keep them here. Transcripts and summaries stay either way."
    public static let downloadThenDeleteKey = "Download, Then Delete"
    public static let deleteWithoutRecordingsKey = "Delete Without Recordings"
    /// Two arguments: done, total.
    public static let progressFormatKey = "Downloading recordings from iCloud · %lld of %lld"
    public static let progressDetailKey = "Nothing is deleted from iCloud until every recording is on this device."
    public static let notEnoughSpaceTitleKey = "Not enough space to download the recordings"
    /// One argument: the size text of what is missing.
    public static let notEnoughSpaceMessageFormatKey = "Free up %@ more on this device, then try again. Nothing was deleted from iCloud."
    public static let downloadFailedTitleKey = "Couldn't download every recording"
    public static let downloadFailedMessageKey = "Nothing was deleted from iCloud. Recordings already downloaded stay on this device. Check your internet connection and try again."
    /// iCloud couldn't be asked which recordings are only there.
    public static let cannotCheckTitleKey = "Couldn't check the recordings in iCloud"
    public static let cannotCheckMessageKey = "Quill couldn't check which recordings are only in iCloud, so nothing was deleted."
    /// Sync paused with nothing running to download with (#838).
    public static let syncPausedTitleKey = "Can't download recordings while sync is paused"
    public static let syncPausedMessageKey = "Nothing was deleted from iCloud. Check the sync status above, then try again."
}

/// What a plain Turn Off Sync says when recordings aren't on this device
/// (#1007): while sync is off they can't be played or downloaded here, so
/// they can be downloaded first. Nothing is deleted either way, so the
/// copy names no place. The titles the delete's notices use for space,
/// failed downloads, and a paused sync fit here too.
public enum NoteAudioTurnOffCopy {
    /// One argument: the size text.
    public static let titleOneFormatKey = "1 recording (about %@) isn't on this device"
    /// Two arguments: the count, then the size text.
    public static let titleManyFormatKey = "%lld recordings (about %@) aren't on this device"
    public static func titleFormatKey(count: Int) -> String {
        count == 1 ? titleOneFormatKey : titleManyFormatKey
    }
    public static let messageKey = "While sync is off, this device can't play them. Download them first to keep them here. Transcripts and summaries stay either way."
    public static let downloadThenTurnOffKey = "Download, Then Turn Off"
    public static let turnOffWithoutDownloadingKey = "Turn Off Without Downloading"
    /// Two arguments: done, total.
    public static let progressFormatKey = "Downloading recordings · %lld of %lld"
    public static let progressDetailKey = "Sync turns off once every recording is on this device."
    /// One argument: the size text of what is missing.
    public static let notEnoughSpaceMessageFormatKey = "Free up %@ more on this device, then try again. Sync is still on."
    public static let downloadFailedMessageKey = "Sync is still on. Recordings already downloaded stay on this device. Check your internet connection and try again."
    public static let cannotCheckTitleKey = "Couldn't check the recordings"
    public static let cannotCheckMessageKey = "Quill couldn't check which recordings aren't on this device. Sync is still on."
    public static let syncPausedMessageKey = "Sync is still on. Check the sync status above, then try again."
}

/// The place-specific copy keys of Turn Off and Delete's recording prompt
/// and notices, for where sync goes (#1007). `.iCloud` is
/// `NoteAudioICloudDeleteCopy`'s own; the buttons and the titles that name
/// no place are shared by both.
public struct NoteAudioPlaceDeleteCopy: Equatable, Sendable {
    public let titleOneFormatKey: String
    public let titleManyFormatKey: String
    public let messageKey: String
    public let progressFormatKey: String
    public let progressDetailKey: String
    public let notEnoughSpaceMessageFormatKey: String
    public let downloadFailedMessageKey: String
    public let cannotCheckTitleKey: String
    public let cannotCheckMessageKey: String
    public let syncPausedMessageKey: String

    public func titleFormatKey(count: Int) -> String {
        count == 1 ? titleOneFormatKey : titleManyFormatKey
    }

    public static let iCloud = NoteAudioPlaceDeleteCopy(
        titleOneFormatKey: NoteAudioICloudDeleteCopy.titleOneFormatKey,
        titleManyFormatKey: NoteAudioICloudDeleteCopy.titleManyFormatKey,
        messageKey: NoteAudioICloudDeleteCopy.messageKey,
        progressFormatKey: NoteAudioICloudDeleteCopy.progressFormatKey,
        progressDetailKey: NoteAudioICloudDeleteCopy.progressDetailKey,
        notEnoughSpaceMessageFormatKey: NoteAudioICloudDeleteCopy.notEnoughSpaceMessageFormatKey,
        downloadFailedMessageKey: NoteAudioICloudDeleteCopy.downloadFailedMessageKey,
        cannotCheckTitleKey: NoteAudioICloudDeleteCopy.cannotCheckTitleKey,
        cannotCheckMessageKey: NoteAudioICloudDeleteCopy.cannotCheckMessageKey,
        syncPausedMessageKey: NoteAudioICloudDeleteCopy.syncPausedMessageKey
    )

    public static let googleDrive = NoteAudioPlaceDeleteCopy(
        titleOneFormatKey: "1 recording (about %@) is only in Google Drive",
        titleManyFormatKey: "%lld recordings (about %@) are only in Google Drive",
        messageKey: "After they're deleted from Google Drive, this device can't get them. Download them first to keep them here. Transcripts and summaries stay either way.",
        progressFormatKey: "Downloading recordings from Google Drive · %lld of %lld",
        progressDetailKey: "Nothing is deleted from Google Drive until every recording is on this device.",
        notEnoughSpaceMessageFormatKey: "Free up %@ more on this device, then try again. Nothing was deleted from Google Drive.",
        downloadFailedMessageKey: "Nothing was deleted from Google Drive. Recordings already downloaded stay on this device. Check your internet connection and try again.",
        cannotCheckTitleKey: "Couldn't check the recordings in Google Drive",
        cannotCheckMessageKey: "Quill couldn't check which recordings are only in Google Drive, so nothing was deleted.",
        syncPausedMessageKey: "Nothing was deleted from Google Drive. Check the sync status above, then try again."
    )
}
