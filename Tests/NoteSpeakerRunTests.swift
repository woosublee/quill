import CryptoKit
import Foundation
import QuillNoteCore

/// The run that finds speakers, shared with the iPhone app: one note at a
/// time, waiting for the models, cancelling, and what a note is told, with
/// fake steps and downloads. Synthetic text only.
@main
struct NoteSpeakerRunTests {
    typealias Run = NoteSpeakerRun<String>

    @MainActor
    static func main() async throws {
        try await testFindsShowsProgressAndSaves()
        try await testOutcomesANoteIsTold()
        try await testAGoneNoteIsToldNothing()
        try await testOneNoteAtATime()
        try await testACancelledRunEndsApartFromTheNextOne()
        try await testCancellingWhileWaitingForTheRecording()
        try await testInterruptingARun()
        try await testSavingGoesOnThroughACancel()
        try await testDownloadThenFind()
        try await testCancellingTheOnlyWaitingNote()
        try await testAskingAgainWhileACancelledDownloadEnds()
        try await testDownloadsFromSettings()
        try await testAnInterruptedDownloadKeepsItsFiles()
        try await testQuittingKeepsWhatWasDownloaded()
        try await testNothingStartsWhereSpeakersCantBeFound()
        print("NoteSpeakerRunTests passed")
    }

    static let transcript = "그럼 회의를 시작할게요 네 저는 금요일까지 할게요 좋아요 다음으로 넘어가요"

    static let timeline: SpeakerTimeline = {
        let turns = [(0, "그럼 회의를 시작할게요"), (1, "네 저는 금요일까지 할게요"), (0, "좋아요 다음으로 넘어가요")]
        var words: [SpeakerTimeline.Word] = []
        var segments: [SpeakerTimeline.Segment] = []
        for (speaker, text) in turns {
            let start = Double(words.count)
            for word in text.split(separator: " ") {
                words.append(.init(text: String(word), start: Double(words.count), end: Double(words.count) + 0.9))
            }
            segments.append(.init(start: start, end: Double(words.count) - 0.1, speaker: speaker))
        }
        return .init(duration: Double(words.count), segments: segments, words: words)
    }()

    static let model: SpeakerLabelModelFile = {
        let hash = SHA256.hash(data: modelData).map { String(format: "%02x", $0) }.joined()
        return .init(source: .speaker, remotePath: "a.bin", path: "a.bin", bytes: Int64(modelData.count), sha256: hash)
    }()
    static let modelData = Data("synthetic".utf8)

    /// Holds whoever passes until it's opened. It doesn't notice a cancel.
    @MainActor
    final class Gate {
        private(set) var passed = 0
        private(set) var inside = 0
        private(set) var most = 0
        var isOpen = true

        func pass() async {
            passed += 1
            inside += 1
            most = max(most, inside)
            defer { inside -= 1 }
            while !isOpen {
                try? await Task.sleep(nanoseconds: 1_000_000)
                await Task.yield()
            }
        }
    }

    /// The app around the run.
    @MainActor
    final class App {
        let run: Run
        let root: URL
        let store: SpeakerLabelModelStore
        let audioGate = Gate(), analysis = Gate(), saveGate = Gate(), download = Gate()
        var hasAudio = true
        var answer: Run.Transcript = .text(NoteSpeakerRunTests.transcript)
        var result: Result<SpeakerTimeline, Error> = .success(NoteSpeakerRunTests.timeline)
        var reports: [Double] = []
        var finishes = true
        var saves = true
        var downloadError: Error?
        var log: [String] = []
        var saved: [String] = []
        var costly: [Bool] = []

        init(isInstalled: Bool = true, isAvailable: Bool = true) {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("speaker-run-tests-\(UUID().uuidString)")
            store = SpeakerLabelModelStore(rootDirectory: root, files: isInstalled ? [] : [NoteSpeakerRunTests.model])
            let asked = Asked()
            run = Run(modelStore: store, isAvailable: isAvailable) { allowsCostlyNetwork in
                asked.add(allowsCostlyNetwork)
                return { _, destination, progress in
                    progress(3)
                    try await asked.wait()
                    try NoteSpeakerRunTests.modelData.write(to: destination)
                }
            }
            asked.onWait = { [weak self] in
                guard let self else { return }
                await download.pass()
                if let downloadError { throw downloadError }
            }
            asked.onAdd = { [weak self] in self?.costly.append($0) }
            run.downloadChanged = { [weak self] in self?.log.append($0 ? "download" : "download ended") }
            run.steps = .init(
                began: { [weak self] in self?.log.append("began \($0)") },
                ended: { [weak self] in self?.log.append("ended \($0)\($1 ? "" : " late")") },
                cancelled: { [weak self] in self?.log.append("cancelled \($0)") },
                audio: { [weak self] _ in
                    guard let self else { return nil }
                    await audioGate.pass()
                    return hasAudio ? URL(fileURLWithPath: "/synthetic.wav") : nil
                },
                languageCode: { _ in "ko" },
                analyze: { [weak self] _, language, progress in
                    precondition(language == "ko")
                    guard let self else { throw CancellationError() }
                    for value in await reports { progress(value) }
                    await analysis.pass()
                    return try await result.get()
                },
                transcript: { [weak self] _ in self?.answer ?? .gone },
                willFinish: { [weak self] _ in self?.finishes ?? false },
                save: { [weak self] id, labels in
                    guard let self else { return false }
                    precondition(labels.speakers.count == 2)
                    await saveGate.pass()
                    if saves { saved.append(id) }
                    return saves
                })
        }

        deinit { try? FileManager.default.removeItem(at: root) }
    }

    /// Lets the download, which starts off the main actor, reach the app.
    final class Asked: @unchecked Sendable {
        @MainActor var onAdd: (Bool) -> Void = { _ in }
        @MainActor var onWait: () async throws -> Void = {}

        func add(_ value: Bool) { MainActor.assumeIsolated { onAdd(value) } }
        @MainActor func wait() async throws { try await onWait() }
    }

    @MainActor
    static func wait(_ what: String, until condition: @MainActor () -> Bool) async throws {
        for _ in 0..<2_000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        preconditionFailure("timed out: \(what)")
    }

    /// Long enough for something that shouldn't happen to happen.
    static func settle() async throws { try await Task.sleep(nanoseconds: 30_000_000) }

    @MainActor
    static func testFindsShowsProgressAndSaves() async throws {
        let app = App()
        app.audioGate.isOpen = false
        app.analysis.isOpen = false
        app.reports = [0.4]
        app.run.start("a")
        app.run.start("a")
        precondition(app.run.isBusy("a") && app.run.work["a"]?.progress == nil)
        try await wait("audio") { app.audioGate.passed == 1 }
        precondition(app.run.work["a"]?.progress == nil, "no progress while the recording downloads")
        app.audioGate.isOpen = true
        try await wait("progress") { app.run.work["a"]?.progress == 0.4 }
        app.analysis.isOpen = true
        try await wait("end") { !app.run.isBusy("a") }
        precondition(app.saved == ["a"] && app.run.notices.isEmpty && app.log == ["began a", "ended a"])

        // Progress never goes back.
        app.analysis.isOpen = false
        app.reports = [0.6, 0.2]
        app.run.start("a")
        try await wait("progress") { app.run.work["a"]?.progress == 0.6 }
        try await settle()
        precondition(app.run.work["a"]?.progress == 0.6)
        app.analysis.isOpen = true
        try await wait("end") { !app.run.isBusy("a") }
    }

    @MainActor
    static func testOutcomesANoteIsTold() async throws {
        func notice(_ prepare: (App) -> Void) async throws -> NoteSpeakerRunNotice? {
            let app = App()
            prepare(app)
            app.run.start("a")
            try await wait("end") { !app.run.isBusy("a") }
            precondition(app.saved.isEmpty && app.log == ["began a", "ended a"])
            let notice = app.run.notices["a"]
            app.run.dismissNotice("a")
            precondition(app.run.notices.isEmpty)
            return notice
        }
        let noAudio = try await notice { $0.hasAudio = false }
        let failed = try await notice { $0.result = .failure(URLError(.unknown)) }
        let unreadable = try await notice { $0.answer = .unreadable }
        let otherText = try await notice { $0.answer = .text("Это совсем другой текст на другом языке") }
        let unsaved = try await notice { $0.saves = false }
        precondition([noAudio, failed, unreadable, otherText, unsaved].allSatisfy { $0 == .failed })
        let single = try await notice {
            $0.result = .success(.init(duration: 3, segments: [.init(start: 0, end: 3, speaker: 0)], words: []))
        }
        precondition(single == .singleSpeaker)
    }

    @MainActor
    static func testAGoneNoteIsToldNothing() async throws {
        for prepare in [{ $0.answer = .gone }, { $0.finishes = false }] as [(App) -> Void] {
            let app = App()
            prepare(app)
            app.run.start("a")
            try await wait("end") { !app.run.isBusy("a") }
            precondition(app.saved.isEmpty && app.run.notices.isEmpty && app.log == ["began a", "ended a"])
        }
    }

    @MainActor
    static func testOneNoteAtATime() async throws {
        let app = App()
        app.analysis.isOpen = false
        for id in ["a", "b", "c"] { app.run.start(id) }
        try await wait("start") { app.analysis.passed == 1 }
        app.run.cancel("b")
        app.analysis.isOpen = true
        try await wait("all") { app.run.work.isEmpty }
        precondition(app.analysis.most == 1 && app.saved == ["a", "c"])
        precondition(app.log == ["began a", "cancelled b", "ended a", "began c", "ended c"], "a note cancelled in line never begins")
    }

    @MainActor
    static func testACancelledRunEndsApartFromTheNextOne() async throws {
        let app = App()
        app.analysis.isOpen = false
        app.run.start("a")
        try await wait("start") { app.analysis.passed == 1 }
        app.run.cancel("a")
        precondition(!app.run.isBusy("a"), "it's gone from the screen at once")
        app.run.start("a")
        try await settle()
        precondition(app.analysis.passed == 1, "the models are still in use")
        app.analysis.isOpen = true
        try await wait("end") { !app.run.isBusy("a") }
        precondition(app.saved == ["a"] && app.run.notices.isEmpty, "only the second one is saved")
        precondition(app.log == ["began a", "cancelled a", "ended a late", "began a", "ended a"])
    }

    @MainActor
    static func testCancellingWhileWaitingForTheRecording() async throws {
        let app = App()
        app.audioGate.isOpen = false
        app.hasAudio = false
        app.run.start("a")
        try await wait("audio") { app.audioGate.passed == 1 }
        app.run.forget("a")
        app.audioGate.isOpen = true
        try await wait("end") { app.log.last == "ended a late" }
        precondition(app.run.notices.isEmpty && app.analysis.passed == 0, "cancelling isn't a failure")
    }

    @MainActor
    static func testInterruptingARun() async throws {
        let app = App()
        app.run.interrupt("a")
        precondition(app.run.notices.isEmpty, "nothing runs")
        app.analysis.isOpen = false
        app.run.start("a")
        try await wait("start") { app.analysis.passed == 1 }
        app.run.interrupt("a")
        precondition(!app.run.isBusy("a") && app.run.notices["a"] == .interrupted)
        app.analysis.isOpen = true
        try await wait("end") { app.log.last == "ended a late" }
        precondition(app.saved.isEmpty)
    }

    @MainActor
    static func testSavingGoesOnThroughACancel() async throws {
        let app = App()
        app.saveGate.isOpen = false
        app.run.start("a")
        try await wait("save") { app.saveGate.passed == 1 }
        app.run.interrupt("a")
        precondition(app.run.isBusy("a") && app.run.notices.isEmpty, "labels being saved don't also read as failed")
        app.saves = false
        app.run.cancel("a")
        app.saveGate.isOpen = true
        try await wait("end") { app.log.last == "ended a late" }
        precondition(app.run.notices.isEmpty, "a cancelled note isn't told")
    }

    @MainActor
    static func testDownloadThenFind() async throws {
        let app = App(isInstalled: false)
        precondition(app.run.model == .notInstalled)
        app.downloadError = URLError(.notConnectedToInternet)
        app.run.start("a", allowingCostlyNetwork: true)
        precondition(app.run.isWaitingForModel("a") && !app.run.canDeleteModel)
        try await wait("failure") { !app.run.isBusy("a") }
        precondition(app.run.notices["a"] == .modelDownloadFailed(.download) && app.run.modelError == .download)
        precondition(app.run.hasPartialModel, "the next try continues from it")

        app.downloadError = nil
        app.download.isOpen = false
        app.run.start("a")
        precondition(app.run.modelError == nil && app.run.notices.isEmpty)
        try await wait("bytes") { app.run.model == .downloading(bytes: 3) }
        app.run.start("b", allowingCostlyNetwork: true)
        app.download.isOpen = true
        try await wait("labels") { app.run.work.isEmpty }
        precondition(Set(app.saved) == ["a", "b"] && app.run.model == .installed)
        precondition(app.costly == [true, false], "only the note that starts a download decides its network")
        precondition(app.log.prefix(4) == ["download", "download ended", "download", "download ended"])
        app.run.deleteModel()
        precondition(app.run.model == .notInstalled && !app.run.hasPartialModel)
    }

    @MainActor
    static func testCancellingTheOnlyWaitingNote() async throws {
        let app = App(isInstalled: false)
        app.download.isOpen = false
        app.run.start("a")
        app.run.start("b")
        try await wait("download") { app.download.passed == 1 }
        app.run.cancel("a")
        precondition(app.run.isWaitingForModel("b"))
        app.run.cancelWaiting()
        precondition(app.run.work.isEmpty)
        app.download.isOpen = true
        try await wait("end") { app.run.model == .notInstalled }
        precondition(!app.run.hasPartialModel && app.run.modelError == nil && app.run.notices.isEmpty)
        precondition(app.costly.count == 1 && app.saved.isEmpty)
    }

    @MainActor
    static func testAskingAgainWhileACancelledDownloadEnds() async throws {
        let app = App(isInstalled: false)
        app.download.isOpen = false
        app.run.start("a", allowingCostlyNetwork: true)
        try await wait("download") { app.download.passed == 1 }
        app.run.cancel("a")
        app.run.start("a")
        app.download.isOpen = true
        try await wait("labels") { !app.run.isBusy("a") }
        precondition(app.saved == ["a"], "the new request isn't dropped")
        precondition(app.costly == [true, false], "it doesn't take over the cancelled one's network")

        // Cancelled in Settings while an earlier cancel still winds down.
        app.run.deleteModel()
        app.download.isOpen = false
        app.run.start("a")
        try await wait("another download") { app.download.passed == 3 }
        app.run.cancel("a")
        app.run.start("a")
        app.run.cancelModelInstall()
        app.download.isOpen = true
        try await wait("end") { app.run.model == .notInstalled }
        try await settle()
        precondition(app.run.work.isEmpty && app.costly.count == 3, "no download starts again")
    }

    @MainActor
    static func testDownloadsFromSettings() async throws {
        for (startsInSettings, takesOver, goesOn) in [
            (true, false, true), (false, true, true), (false, false, false),
        ] {
            let app = App(isInstalled: false)
            app.download.isOpen = false
            if startsInSettings { app.run.installModel() }
            app.run.start("a")
            if !startsInSettings { app.run.installModel(takingOver: takesOver) }
            try await wait("download") { app.download.passed == 1 }
            app.run.cancel("a")
            app.download.isOpen = true
            try await wait("end") { app.log.last == "download ended" }
            precondition(app.run.model == (goesOn ? .installed : .notInstalled))
            precondition(app.costly.count == 1 && app.saved.isEmpty)
        }
    }

    @MainActor
    static func testAnInterruptedDownloadKeepsItsFiles() async throws {
        let app = App(isInstalled: false)
        app.run.interruptModelInstall()
        app.download.isOpen = false
        app.run.start("a")
        try await wait("download") { app.download.passed == 1 }
        app.run.interruptModelInstall()
        app.download.isOpen = true
        try await wait("end") { !app.run.isBusy("a") }
        precondition(app.run.notices["a"] == .modelDownloadFailed(.download) && app.run.modelError == .download)
        precondition(app.run.hasPartialModel && app.costly.count == 1)
        app.run.start("a")
        try await wait("labels") { !app.run.isBusy("a") }
        precondition(app.saved == ["a"] && app.costly.count == 2)
        precondition(app.download.passed == 1, "a file already here isn't downloaded again")
    }

    @MainActor
    static func testQuittingKeepsWhatWasDownloaded() async throws {
        let app = App(isInstalled: false)
        app.download.isOpen = false
        app.run.start("a")
        try await wait("download") { app.download.passed == 1 }
        app.run.stopForQuit()
        app.download.isOpen = true
        try await wait("end") { app.log.last == "download ended" }
        precondition(app.run.hasPartialModel && app.run.work.isEmpty && app.run.notices.isEmpty)
        precondition(app.run.modelError == nil && app.costly.count == 1)
    }

    @MainActor
    static func testNothingStartsWhereSpeakersCantBeFound() async throws {
        let app = App(isInstalled: false, isAvailable: false)
        app.run.start("a")
        app.run.installModel()
        try await settle()
        precondition(app.run.work.isEmpty && app.run.model == .notInstalled && app.log.isEmpty && app.costly.isEmpty)
    }
}
