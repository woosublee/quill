import Foundation

/// Quill Dev links the models Quill downloaded, never writing Quill's files (#972).
@main
struct DevelopmentModelSharingTests {
    static func main() throws {
        try testLinksQuillsModelsWithoutCopying()
        try testLeavesDownloadsInProgressAndBackupsAlone()
        try testKeepsQuillDevsOwnFiles()
        try testLinksALocalAIModelOnlyWhole()
        try testDeletingInQuillDevKeepsQuillsFile()
        try testReplacingInQuillDevKeepsQuillsFile()
        try testLinksSpeakerModelsOnlyWhenQuillHasThemAll()
        try testLeavesSpeakerModelsAloneWhileQuillDevDownloadsThem()
        try testIgnoringQuillRemovesOnlyItsLinks()
        try testIgnoringQuillRemovesLinksAfterQuillReplacedItsCopy()
        try testRelinksAtTheNextLaunchAfterDeleting()
        try testDropsAModelQuillReplacedWhileLinking()
        try testKeepsNoLinksWhenTheRecordCantBeSaved()
        print("DevelopmentModelSharingTests passed")
    }

    private static let models = DevelopmentModelSharing.Models(
        localAI: [["model.gguf"], ["split-1.gguf", "split-2.gguf"]],
        speakerFolderName: "speaker-model-1",
        speakerFiles: [("a/one.bin", 4), ("b/two.bin", 3)]
    )
    private static let speaker = "SpeakerLabels/Models/speaker-model-1"

    private static func testLinksQuillsModelsWithoutCopying() throws {
        try withFolders { quill, dev in
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-test.bin")
            try write("qwen", to: quill, "LocalAI/Models/model.gguf")

            let result = apply(quill, dev)

            check(result.linked == ["LocalWhisper/Models/ggml-test.bin", "LocalAI/Models/model.gguf"], "links both")
            check(isSameFile(dev, quill, "LocalWhisper/Models/ggml-test.bin"), "a hard link, not a copy")
            try check(read(dev, "LocalAI/Models/model.gguf") == "qwen", "reads Quill's contents")
            check(apply(quill, dev).linked.isEmpty, "a second launch links nothing new")
            check(shared(dev) == ["ggml-test.bin", "model.gguf"], "lists what is Quill's")
        }
    }

    private static func testLeavesDownloadsInProgressAndBackupsAlone() throws {
        try withFolders { quill, dev in
            try write("half", to: quill, "LocalAI/Models/model.gguf.download")
            try write("old", to: quill, "LocalWhisper/Models/ggml-test.bin.backup-\(UUID().uuidString)")
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-other.bin")
            try write("mine", to: dev, "LocalWhisper/Models/ggml-other.bin.download")

            check(apply(quill, dev).linked.isEmpty, "Quill's partial files and Quill Dev's download stay as they are")
            try check(read(dev, "LocalWhisper/Models/ggml-other.bin.download") == "mine", "Quill Dev's download kept")
        }
    }

    private static func testKeepsQuillDevsOwnFiles() throws {
        try withFolders { quill, dev in
            try write("quill", to: quill, "LocalAI/Models/model.gguf")
            try write("dev", to: dev, "LocalAI/Models/model.gguf")

            check(apply(quill, dev).linked.isEmpty, "Quill Dev's own file stays")
            try check(read(dev, "LocalAI/Models/model.gguf") == "dev", "not replaced")
            check(apply(quill, dev, ignoring: true).removed.isEmpty, "ignoring Quill doesn't delete Quill Dev's own file")
            try check(read(dev, "LocalAI/Models/model.gguf") == "dev", "still there")
        }
    }

    /// A model of several files never gets files from two versions.
    private static func testLinksALocalAIModelOnlyWhole() throws {
        try withFolders { quill, dev in
            try write("new 1", to: quill, "LocalAI/Models/split-1.gguf")
            check(apply(quill, dev).linked.isEmpty, "not while Quill has half of it")

            try write("new 2", to: quill, "LocalAI/Models/split-2.gguf")
            try write("old 1", to: dev, "LocalAI/Models/split-1.gguf")
            check(apply(quill, dev).linked.isEmpty, "not while Quill Dev has a file of its own")
            check(!exists(dev, "LocalAI/Models/split-2.gguf"), "the other file isn't linked beside it")

            try FileManager.default.removeItem(at: dev.appendingPathComponent("LocalAI/Models/split-1.gguf"))
            check(apply(quill, dev).linked == ["LocalAI/Models/split-1.gguf", "LocalAI/Models/split-2.gguf"],
                  "the whole model")
            try write("unknown", to: quill, "LocalAI/Models/other.gguf")
            check(apply(quill, dev).linked.isEmpty, "a file of no known model isn't linked")
        }
    }

    private static func testDeletingInQuillDevKeepsQuillsFile() throws {
        try withFolders { quill, dev in
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-test.bin")
            apply(quill, dev)

            try FileManager.default.removeItem(at: dev.appendingPathComponent("LocalWhisper/Models/ggml-test.bin"))

            try check(read(quill, "LocalWhisper/Models/ggml-test.bin") == "whisper", "Quill's file kept")
            check(shared(dev).isEmpty, "forgotten")
        }
    }

    /// An update or a new download renames a temporary file over the link,
    /// as every model installer does.
    private static func testReplacingInQuillDevKeepsQuillsFile() throws {
        try withFolders { quill, dev in
            try write("v1", to: quill, "LocalAI/Models/model.gguf")
            apply(quill, dev)

            try write("v2", to: dev, "LocalAI/Models/model.gguf.download")
            _ = try FileManager.default.replaceItemAt(
                dev.appendingPathComponent("LocalAI/Models/model.gguf"),
                withItemAt: dev.appendingPathComponent("LocalAI/Models/model.gguf.download"))

            try check(read(dev, "LocalAI/Models/model.gguf") == "v2", "Quill Dev has its new file")
            try check(read(quill, "LocalAI/Models/model.gguf") == "v1", "Quill's file unchanged")
            check(shared(dev).isEmpty, "no longer Quill's")
            check(apply(quill, dev, ignoring: true).removed.isEmpty, "Quill Dev's new file isn't removed")
        }
    }

    private static func testLinksSpeakerModelsOnlyWhenQuillHasThemAll() throws {
        try withFolders { quill, dev in
            try write("1234", to: quill, "\(speaker)/a/one.bin")
            check(apply(quill, dev).linked.isEmpty, "half a model isn't linked")
            try write("12", to: quill, "\(speaker)/b/two.bin")
            check(apply(quill, dev).linked.isEmpty, "a file of the wrong size isn't linked")

            try write("123", to: quill, "\(speaker)/b/two.bin")
            check(apply(quill, dev).linked == [speaker], "the whole model is linked")
            check(isSameFile(dev, quill, "\(speaker)/b/two.bin"), "as hard links")
            check(!exists(dev, "\(speaker).linking"), "no staging folder left")
            check(shared(dev) == ["speaker-model-1"], "listed as Quill's")
        }
    }

    private static func testLeavesSpeakerModelsAloneWhileQuillDevDownloadsThem() throws {
        try withFolders { quill, dev in
            try write("1234", to: quill, "\(speaker)/a/one.bin")
            try write("123", to: quill, "\(speaker)/b/two.bin")
            try write("12", to: dev, "\(speaker).partial/a/one.bin")

            check(apply(quill, dev).linked.isEmpty, "Quill Dev's download continues")
            check(!exists(dev, speaker), "nothing put in its place")
        }
    }

    private static func testIgnoringQuillRemovesOnlyItsLinks() throws {
        try withFolders { quill, dev in
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-test.bin")
            try write("1234", to: quill, "\(speaker)/a/one.bin")
            try write("123", to: quill, "\(speaker)/b/two.bin")
            try write("mine", to: dev, "LocalAI/Models/model.gguf")
            apply(quill, dev)

            let result = apply(quill, dev, ignoring: true)

            check(result.removed == ["LocalWhisper/Models/ggml-test.bin", speaker], "removes the links")
            check(!exists(dev, "LocalWhisper/Models/ggml-test.bin") && !exists(dev, speaker), "gone from Quill Dev")
            try check(read(quill, "LocalWhisper/Models/ggml-test.bin") == "whisper", "Quill's file kept")
            try check(read(quill, "\(speaker)/b/two.bin") == "123", "Quill's speaker model kept")
            try check(read(dev, "LocalAI/Models/model.gguf") == "mine", "Quill Dev's own model kept")
            check(apply(quill, dev, ignoring: true).linked.isEmpty, "links nothing while ignoring")
            check(!exists(dev, DevelopmentModelSharing.recordName), "no record left")
        }
    }

    /// Quill updating or deleting its own copy leaves Quill Dev's link to the
    /// old file; it's still known as a link and removed.
    private static func testIgnoringQuillRemovesLinksAfterQuillReplacedItsCopy() throws {
        try withFolders { quill, dev in
            try write("v1", to: quill, "LocalWhisper/Models/ggml-test.bin")
            try write("v1", to: quill, "LocalAI/Models/model.gguf")
            apply(quill, dev)
            try FileManager.default.removeItem(at: quill.appendingPathComponent("LocalWhisper/Models/ggml-test.bin"))
            try write("v2", to: quill, "LocalAI/Models/model.gguf.download")
            _ = try FileManager.default.replaceItemAt(
                quill.appendingPathComponent("LocalAI/Models/model.gguf"),
                withItemAt: quill.appendingPathComponent("LocalAI/Models/model.gguf.download"))

            check(shared(dev) == ["ggml-test.bin", "model.gguf"], "still listed as Quill's")
            let result = apply(quill, dev, ignoring: true)

            check(result.removed == ["LocalAI/Models/model.gguf", "LocalWhisper/Models/ggml-test.bin"], "both removed")
            try check(read(quill, "LocalAI/Models/model.gguf") == "v2", "Quill's new file kept")
        }
    }

    private static func testRelinksAtTheNextLaunchAfterDeleting() throws {
        try withFolders { quill, dev in
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-test.bin")
            apply(quill, dev)
            try FileManager.default.removeItem(at: dev.appendingPathComponent("LocalWhisper/Models/ggml-test.bin"))

            check(apply(quill, dev).linked == ["LocalWhisper/Models/ggml-test.bin"], "linked again")
        }
    }

    /// Quill updates a model of two files while Quill Dev links them.
    private static func testDropsAModelQuillReplacedWhileLinking() throws {
        try withFolders { quill, dev in
            try write("v1 one", to: quill, "LocalAI/Models/split-1.gguf")
            try write("v1 two", to: quill, "LocalAI/Models/split-2.gguf")

            let result = DevelopmentModelSharing.apply(
                production: quill, development: dev, ignoresProduction: false, models: models,
                afterLink: { path in
                    guard path == "LocalAI/Models/split-2.gguf" else { return }
                    try? write("v2 one", to: quill, "LocalAI/Models/split-1.gguf.download")
                    _ = try? FileManager.default.replaceItemAt(
                        quill.appendingPathComponent("LocalAI/Models/split-1.gguf"),
                        withItemAt: quill.appendingPathComponent("LocalAI/Models/split-1.gguf.download"))
                })

            check(result.linked.isEmpty, "a model whose files changed while linking isn't kept")
            check(!exists(dev, "LocalAI/Models/split-1.gguf") && !exists(dev, "LocalAI/Models/split-2.gguf"),
                  "neither file is left")
            check(shared(dev).isEmpty, "nothing recorded")
            check(apply(quill, dev).linked.count == 2, "linked whole at the next launch")
        }
    }

    private static func testKeepsNoLinksWhenTheRecordCantBeSaved() throws {
        try withFolders { quill, dev in
            try write("whisper", to: quill, "LocalWhisper/Models/ggml-test.bin")
            // A folder where the record goes: it can't be written.
            try FileManager.default.createDirectory(
                at: dev.appendingPathComponent(DevelopmentModelSharing.recordName), withIntermediateDirectories: true)
            try write("x", to: dev, "\(DevelopmentModelSharing.recordName)/keep")

            check(apply(quill, dev).linked.isEmpty, "no link it couldn't find again")
            check(!exists(dev, "LocalWhisper/Models/ggml-test.bin"), "the link is removed")
            try check(read(quill, "LocalWhisper/Models/ggml-test.bin") == "whisper", "Quill's file kept")
        }
    }

    // MARK: Helpers

    @discardableResult
    private static func apply(_ quill: URL, _ dev: URL, ignoring: Bool = false) -> DevelopmentModelSharing.Result {
        DevelopmentModelSharing.apply(production: quill, development: dev, ignoresProduction: ignoring, models: models)
    }

    private static func shared(_ dev: URL) -> [String] {
        DevelopmentModelSharing.sharedModels(development: dev, speakerFolderName: models.speakerFolderName)
    }

    private static func withFolders(_ body: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DevelopmentModelSharingTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root.appendingPathComponent("Quill"), root.appendingPathComponent("Quill Dev"))
    }

    private static func write(_ text: String, to root: URL, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private static func read(_ root: URL, _ path: String) throws -> String {
        String(decoding: try Data(contentsOf: root.appendingPathComponent(path)), as: UTF8.self)
    }

    private static func exists(_ root: URL, _ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path)
    }

    private static func isSameFile(_ dev: URL, _ quill: URL, _ path: String) -> Bool {
        let left = DevelopmentModelSharing.fileID(dev.appendingPathComponent(path))
        return left != nil && left == DevelopmentModelSharing.fileID(quill.appendingPathComponent(path))
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) rethrows {
        guard try condition() else { fatalError("DevelopmentModelSharingTests: \(message)") }
    }
}
