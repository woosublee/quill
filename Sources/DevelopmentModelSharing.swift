import Foundation

/// Quill Dev uses the models the released Quill downloaded on this Mac, so
/// they aren't downloaded twice (#972). At launch it hard-links each model
/// Quill has and it doesn't into its own folder. Quill's files are never
/// written: every download, update, and delete writes a temporary file and
/// renames it into place, so replacing or deleting a file in Quill Dev only
/// changes its own link. The released app never runs this
/// (`DevelopmentModelSharing+Live.swift`).
enum DevelopmentModelSharing {
    /// Set in Settings › Debug to test a first download: at the next launch
    /// Quill Dev removes the links it made and links nothing.
    static let ignoresProductionModelsKey = "debugIgnoresProductionModels"
    static let productionAppName = "Quill"

    static let whisperFolder = "LocalWhisper/Models"
    static let localAIFolder = "LocalAI/Models"
    static let speakerFolder = "SpeakerLabels/Models"
    /// The links made, by path below Quill Dev's folder, so they are known
    /// even after Quill replaces or deletes its own copy.
    static let recordName = "SharedModelLinks.json"

    /// What a launch needs to know about the models.
    struct Models {
        /// Each Local AI model's file names: a model is linked whole or not at
        /// all, so its files never come from two versions.
        var localAI: [[String]]
        var speakerFolderName: String
        var speakerFiles: [(path: String, bytes: Int64)]
    }

    struct Result: Equatable {
        /// Paths below Quill Dev's folder, linked at this launch.
        var linked: [String] = []
        /// Paths below Quill Dev's folder, unlinked because Quill's models
        /// are ignored.
        var removed: [String] = []
    }

    /// A file on disk: the same for every hard link to it.
    struct FileID: Codable, Equatable {
        var device: Int
        var file: Int
    }

    @discardableResult
    static func apply(
        production: URL, development: URL, ignoresProduction: Bool, models: Models,
        afterLink: (String) -> Void = { _ in }
    ) -> Result {
        var record = currentLinks(in: development)
        var result = link(
            production: production, development: development, ignoresProduction: ignoresProduction,
            models: models, record: &record, afterLink: afterLink)
        // A link the record doesn't hold couldn't be found again, so it isn't kept.
        if !save(record, in: development), !result.linked.isEmpty {
            for path in result.linked {
                try? FileManager.default.removeItem(at: development.appendingPathComponent(path))
            }
            result.linked = []
        }
        return result
    }

    private static func link(
        production: URL, development: URL, ignoresProduction: Bool, models: Models,
        record: inout [String: FileID], afterLink: (String) -> Void
    ) -> Result {
        var result = Result()

        if ignoresProduction {
            let speakerPrefix = "\(speakerFolder)/\(models.speakerFolderName)/"
            var removedSpeaker = false
            for path in record.keys.sorted() {
                let url = development.appendingPathComponent(path)
                guard (try? FileManager.default.removeItem(at: url)) != nil else { continue }
                record[path] = nil
                if path.hasPrefix(speakerPrefix) {
                    removedSpeaker = true
                } else {
                    result.removed.append(path)
                }
            }
            if removedSpeaker {
                // Quill Dev's own download moves a whole folder into place, so
                // a folder that held links held only links.
                try? FileManager.default.removeItem(at: development.appendingPathComponent(
                    "\(speakerFolder)/\(models.speakerFolderName)", isDirectory: true))
                result.removed.append("\(speakerFolder)/\(models.speakerFolderName)")
            }
            return result
        }

        func linkAll(_ paths: [String]) -> Bool {
            var made: [String] = []
            func undo() -> Bool {
                for path in made {
                    try? FileManager.default.removeItem(at: development.appendingPathComponent(path))
                    record[path] = nil
                }
                return false
            }
            for path in paths {
                guard let id = link(production.appendingPathComponent(path), development.appendingPathComponent(path))
                else { return undo() }
                record[path] = id
                made.append(path)
                afterLink(path)
            }
            // Quill replaced a file while they were linked: they may come from
            // two versions, so none is kept.
            guard paths.allSatisfy({
                fileID(production.appendingPathComponent($0)) == record[$0]
            }) else { return undo() }
            return true
        }

        // Native Whisper: one file each.
        for name in fileNames(in: production.appendingPathComponent(whisperFolder)) where isModelFile(name) {
            let path = "\(whisperFolder)/\(name)"
            guard isRegularFile(production.appendingPathComponent(path)), !hasAny(name, in: whisperFolder, development)
            else { continue }
            if linkAll([path]) { result.linked.append(path) }
        }

        // Local AI: only a whole model Quill has, of which Quill Dev has nothing.
        for names in models.localAI where !names.isEmpty {
            let paths = names.map { "\(localAIFolder)/\($0)" }
            guard paths.allSatisfy({ isRegularFile(production.appendingPathComponent($0)) }),
                  !names.contains(where: { hasAny($0, in: localAIFolder, development) }),
                  linkAll(paths) else { continue }
            result.linked += paths
        }

        // Speaker models: a tree, linked into a temporary folder and moved into
        // place whole, so Quill Dev never sees half a model.
        let speakerModel = "\(speakerFolder)/\(models.speakerFolderName)"
        let isComplete = !models.speakerFiles.isEmpty && models.speakerFiles.allSatisfy {
            size(of: production.appendingPathComponent("\(speakerModel)/\($0.path)")) == $0.bytes
        }
        let target = development.appendingPathComponent(speakerModel, isDirectory: true)
        let partial = development.appendingPathComponent(speakerModel + ".partial", isDirectory: true)
        let staging = development.appendingPathComponent(speakerModel + ".linking", isDirectory: true)
        if isComplete, !entryExists(target), !entryExists(partial) {
            try? FileManager.default.removeItem(at: staging)
            var ids: [String: FileID] = [:]
            for file in models.speakerFiles {
                guard let id = link(production.appendingPathComponent("\(speakerModel)/\(file.path)"),
                                    staging.appendingPathComponent(file.path)) else { break }
                ids["\(speakerModel)/\(file.path)"] = id
            }
            if ids.count == models.speakerFiles.count,
               (try? FileManager.default.moveItem(at: staging, to: target)) != nil {
                record.merge(ids) { $1 }
                result.linked.append(speakerModel)
            } else {
                try? FileManager.default.removeItem(at: staging)
            }
        }
        return result
    }

    /// The models in Quill Dev's folders that are links it made, for Settings ›
    /// Debug: file names, and the speaker model's folder name.
    static func sharedModels(development: URL, speakerFolderName: String) -> [String] {
        let speakerPrefix = "\(speakerFolder)/\(speakerFolderName)/"
        return Set(currentLinks(in: development).keys.map { path in
            path.hasPrefix(speakerPrefix) ? speakerFolderName : (path as NSString).lastPathComponent
        }).sorted()
    }

    // MARK: The record

    /// The recorded links still in place: one deleted or replaced by Quill Dev
    /// is its own file now, and is forgotten.
    private static func currentLinks(in development: URL) -> [String: FileID] {
        let url = development.appendingPathComponent(recordName)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode([String: FileID].self, from: data) else { return [:] }
        return record.filter { path, id in fileID(development.appendingPathComponent(path)) == id }
    }

    /// False when the record couldn't be written.
    private static func save(_ record: [String: FileID], in development: URL) -> Bool {
        let url = development.appendingPathComponent(recordName)
        guard !record.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return true
        }
        guard let data = try? JSONEncoder().encode(record) else { return false }
        try? FileManager.default.createDirectory(at: development, withIntermediateDirectories: true)
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    // MARK: Files

    /// A name ending in `.download` is a download in progress, and one with
    /// `.backup-` is kept during an update; neither is linked.
    private static func isModelFile(_ name: String) -> Bool {
        !name.hasPrefix(".") && !name.hasSuffix(".download") && !name.contains(".backup-")
    }

    /// Quill Dev has the file, a download of it, or a backup of it.
    private static func hasAny(_ name: String, in folder: String, _ development: URL) -> Bool {
        let directory = development.appendingPathComponent(folder)
        return fileNames(in: directory).contains { $0 == name || $0 == name + ".download" || $0.hasPrefix(name + ".backup-") }
    }

    private static func fileNames(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    private static func link(_ source: URL, _ destination: URL) -> FileID? {
        do {
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.linkItem(at: source, to: destination)
            return fileID(destination)
        } catch {
            return nil
        }
    }

    /// A plain file, not a symbolic link; Local AI refuses those.
    private static func isRegularFile(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular
    }

    private static func entryExists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func size(of url: URL) -> Int64? {
        guard isRegularFile(url) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
    }

    static func fileID(_ url: URL) -> FileID? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let device = attributes[.systemNumber] as? Int,
              let file = attributes[.systemFileNumber] as? Int else { return nil }
        return FileID(device: device, file: file)
    }
}
