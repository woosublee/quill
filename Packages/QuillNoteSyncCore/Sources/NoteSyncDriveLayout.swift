import Foundation

/// Where a device syncs its notes: one place at a time (woosublee/quill#1007).
/// Each device chooses on its own when it turns sync on.
public enum NoteSyncDestination: String, CaseIterable, Codable, Sendable {
    case iCloud = "icloud"
    case googleDrive = "google-drive"
}

/// How notes and recordings are laid out in a person's Google Drive
/// `appDataFolder` (woosublee/quill#1007). The folder is flat: every file
/// sits at its top, and what a file holds is in its name and its
/// `appProperties`, so a listing can be read without downloading anything.
///
/// The Mac, the iPhone, and the Dart apps write the same names; the shared
/// fixture `Packages/QuillNoteSyncCore/Fixtures/drive-layout.json` checks
/// them on both sides.
public enum NoteSyncDriveLayout {
    /// The Drive space the files live in.
    public static let space = "appDataFolder"
    /// The format this layout writes. A device that reads a higher one
    /// stops syncing rather than misreading it.
    public static let format = 1

    public static let formatFileName = "quill-sync.json"

    public enum Kind: String, Sendable {
        case format
        case note
        case audio
    }

    /// One Drive file, as a listing gives it.
    public struct File: Equatable, Sendable {
        public let id: String
        public let name: String
        public let appProperties: [String: String]
        /// Drive's count of the file's changes (it only grows): a writer
        /// that saw an older one reads the file again before writing.
        public let version: Int64?
        /// When the file last changed, as Drive saw it: how old a recording
        /// part is, so a leftover search spares one another device just sent.
        public let modifiedTime: Date?

        public init(id: String, name: String, appProperties: [String: String] = [:], version: Int64? = nil, modifiedTime: Date? = nil) {
            self.id = id
            self.name = name
            self.appProperties = appProperties
            self.version = version
            self.modifiedTime = modifiedTime
        }
    }

    /// What a file in the folder is.
    public enum Item: Equatable, Hashable, Sendable {
        case format
        case note(UUID)
        case audio(NoteAudioPartID)
    }

    public enum Property {
        public static let kind = "kind"
        public static let note = "note"
        public static let key = "key"
        public static let index = "index"
        public static let count = "count"
        public static let schema = "schema"
    }

    // MARK: Names

    public static func noteFileName(_ noteID: UUID) -> String {
        "note-\(noteID.uuidString).json"
    }

    public static func audioFileName(_ part: NoteAudioPartID) -> String {
        "audio-\(part.recordName).part"
    }

    public static func formatFileContent() -> Data {
        Data("{\"format\":\(format)}".utf8)
    }

    /// The format a `quill-sync.json` names, or nil when it can't be read.
    /// Decoded strictly, so `true` or `1.5` is not read as a format.
    public static func format(of content: Data) -> Int? {
        struct FormatFile: Decodable { let format: Int }
        return (try? JSONDecoder().decode(FormatFile.self, from: content))?.format
    }

    // MARK: Properties

    public static func noteProperties(_ noteID: UUID, schemaVersion: Int) -> [String: String] {
        [
            Property.kind: Kind.note.rawValue,
            Property.note: noteID.uuidString,
            Property.schema: String(schemaVersion),
        ]
    }

    public static func audioProperties(_ part: NoteAudioPartID, count: Int) -> [String: String] {
        [
            Property.kind: Kind.audio.rawValue,
            Property.note: part.noteID.uuidString,
            Property.key: part.key,
            Property.index: String(part.index),
            Property.count: String(count),
        ]
    }

    public static var formatProperties: [String: String] {
        [Property.kind: Kind.format.rawValue]
    }

    // MARK: Reading

    /// What a file is, read from its name: the name decides, so a file
    /// another app or an older version wrote is never taken for a note.
    /// A name this layout doesn't write is nil and is left alone.
    public static func item(named name: String) -> Item? {
        if name == formatFileName { return .format }
        if name.hasPrefix("note-"), name.hasSuffix(".json") {
            let id = name.dropFirst("note-".count).dropLast(".json".count)
            guard let noteID = UUID(uuidString: String(id)), noteFileName(noteID) == name else { return nil }
            return .note(noteID)
        }
        if name.hasPrefix("audio-"), name.hasSuffix(".part") {
            let recordName = name.dropFirst("audio-".count).dropLast(".part".count)
            guard let part = NoteAudioPartID(recordName: String(recordName)) else { return nil }
            return .audio(part)
        }
        return nil
    }

    public static func item(of file: File) -> Item? {
        item(named: file.name)
    }

    /// Two devices that create the same note or part at once leave two
    /// files with one name. Every device keeps the same one, the smallest
    /// Drive file ID, and the rest are merged into it (a note) or deleted
    /// (a part, whose bytes are the same).
    public struct Duplicates: Equatable, Sendable {
        public let kept: [Item: File]
        /// Files to fold into the kept one and then delete, by item.
        public let extra: [Item: [File]]
        /// Files this layout doesn't write, left alone.
        public let unknown: [File]
    }

    public static func sort(_ files: [File]) -> Duplicates {
        var groups: [Item: [File]] = [:]
        var unknown: [File] = []
        for file in files {
            if let item = item(of: file) {
                groups[item, default: []].append(file)
            } else {
                unknown.append(file)
            }
        }
        var kept: [Item: File] = [:]
        var extra: [Item: [File]] = [:]
        for (item, group) in groups {
            let ordered = group.sorted { $0.id < $1.id }
            kept[item] = ordered[0]
            if ordered.count > 1 { extra[item] = Array(ordered.dropFirst()) }
        }
        return Duplicates(kept: kept, extra: extra, unknown: unknown)
    }
}
