import CryptoKit
import Foundation
import QuillNoteCore

/// Speaker labels in the app (#190): running, storing, correcting, and the
/// model download, with a fake analyzer and downloads. Synthetic text only.
@main
struct SpeakerLabelControllerTests {
    @MainActor
    static func main() async throws {
        try await testLabelsAreMadeAndKept()
        try await testTranscriptChangesAreFittedFromTheSavedLabels()
        try await testCancellingAndDeleting()
        try await testFailureAndSingleSpeaker()
        try await testOneNoteAtATime()
        try await testCancellingADownload()
        try await testFindingSpeakersAgainEndsUndo()
        try await testSummaryNames()
        try await testTypingInTurns()
        try await testUndoAfterTyping()
        try await testHiding()
        try await testShownLabelsForANoteNotOnScreen()
        try await testDeletingLabels()
        try await testFailedSaves()
        try await testLabelsFromAnotherDevice()
        try await testModelDownload()
        try await testDownloadThenLabel()
        try await testCancellingTheWaitForTheModel()
        try await testTypingIsSavedBeforeNewLabels()
        try await testTextThatDoesNotMatch()
        try await testCancelledNoteLeavesTheLine()
        testStore()
        testHelperProgress()
        testPipelineRules()
        print("SpeakerLabelControllerTests passed")
    }

    static let transcript = "그럼 회의를 시작할게요 네 저는 금요일까지 할게요 좋아요 다음으로 넘어가요"

    static let timeline: SpeakerTimeline = {
        let runs = [(0, "그럼 회의를 시작할게요"), (1, "네 저는 금요일까지 할게요"), (0, "좋아요 다음으로 넘어가요")]
        var words: [SpeakerTimeline.Word] = []
        var segments: [SpeakerTimeline.Segment] = []
        var time = 0.0
        for (speaker, text) in runs {
            let start = time
            for word in text.split(separator: " ") {
                words.append(.init(text: String(word), start: time, end: time + 0.9))
                time += 1
            }
            segments.append(.init(start: start, end: time - 0.1, speaker: speaker))
        }
        return .init(duration: time, segments: segments, words: words)
    }()

    static func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("speaker-label-tests-\(UUID().uuidString)")
    }

    /// The app around the controller.
    @MainActor
    final class App {
        var transcripts: [UUID: String] = [:]
        var audioHolds: [UUID: Int] = [:]
        var hasAudio = true
        /// Requests for a recording: all so far, and those still waiting.
        var audioAsked = 0
        var audioRequests = 0
        /// While set, the recording is in iCloud and its download hangs.
        var downloads = Set<UUID>()
        var isDownloadingForPlayer = false
        var cancelledDownloads: [UUID] = []
        let controller: SpeakerLabelController

        init(_ root: URL, files: [SpeakerLabelModelFile] = [],
             download: @escaping SpeakerLabelModelInstaller.Download = { _, _, _ in },
             analyze: @escaping SpeakerLabelController.Analyze = { _, _, _ in SpeakerLabelControllerTests.timeline }) {
            controller = SpeakerLabelController(
                rootDirectory: root, isSupported: true, files: files, download: download, analyze: analyze)
            controller.host = .init(
                transcript: { [unowned self] in transcripts[$0] },
                audio: { [unowned self] id in
                    audioAsked += 1
                    audioRequests += 1
                    defer { audioRequests -= 1 }
                    while downloads.contains(id) { try? await Task.sleep(nanoseconds: 2_000_000) }
                    return hasAudio ? URL(fileURLWithPath: "/synthetic.wav") : nil
                },
                isDownloadingAudio: { [unowned self] _ in isDownloadingForPlayer },
                cancelAudioDownload: { [unowned self] id in
                    cancelledDownloads.append(id)
                    downloads.remove(id)
                },
                languageCode: { _ in "ko" },
                holdAudio: { [unowned self] id, held in audioHolds[id, default: 0] += held ? 1 : -1 })
        }

        func labels(_ id: UUID) -> NoteSpeakerLabels? {
            controller.labels(for: id, transcript: transcripts[id] ?? "")
        }
    }

    @MainActor
    static func wait(_ what: String, until condition: @MainActor () -> Bool) async throws {
        for _ in 0..<1_000 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        preconditionFailure("timed out: \(what)")
    }

    @MainActor
    static func testLabelsAreMadeAndKept() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let app = App(root)
        app.transcripts[id] = transcript
        app.controller.start(id)
        precondition(app.controller.isBusy(id))
        try await wait("labels") { !app.controller.isBusy(id) }
        guard let labels = app.labels(id) else { preconditionFailure("no labels") }
        precondition(labels.speakers.count == 2 && labels.turns.count == 3)
        precondition(app.audioHolds[id] == 0, "the recording is let go again")

        let before = app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") }
        precondition(before != nil && app.labels(id)?.speaker(1)?.name == "민지")
        precondition(app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") } == nil,
                     "no change, nothing to undo")
        precondition(app.controller.edit(id, transcript: "다른 글") { $0.rename(1, to: "준호") } == nil,
                     "labels that aren't on screen aren't changed")

        // Another launch reads them back.
        let again = App(root)
        again.transcripts[id] = transcript
        precondition(again.labels(id) == nil)
        again.controller.update(id, transcript: transcript)
        precondition(again.labels(id)?.speaker(1)?.name == "민지")
        let names = await again.controller.recentNames(excluding: UUID())
        precondition(names.map(\.name) == ["민지"])
        let own = await again.controller.recentNames(excluding: id)
        precondition(own.isEmpty)

        app.controller.restore(before!, for: id, transcript: transcript)
        precondition(app.labels(id)?.speaker(1)?.name == nil, "undo puts the labels back")
    }

    @MainActor
    static func testTranscriptChangesAreFittedFromTheSavedLabels() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let app = App(root)
        app.transcripts[id] = transcript
        app.controller.start(id)
        try await wait("labels") { !app.controller.isBusy(id) }
        app.controller.edit(id, transcript: transcript) { $0.rename(2, to: "준호") }
        let original = app.labels(id)

        app.transcripts[id] = "전혀 다른 글로 바뀌었어요"
        app.controller.update(id, transcript: app.transcripts[id]!)
        precondition(app.controller.isFitting(id))
        try await wait("fitting") { !app.controller.isFitting(id) }
        precondition(app.labels(id) == nil && app.controller.hasLabels(id), "no speakers are guessed for other words")
        // Another text and back before its fitting ends.
        app.controller.update(id, transcript: transcript)
        app.controller.update(id, transcript: transcript + " 끝")
        app.controller.update(id, transcript: transcript)
        try await Task.sleep(nanoseconds: 50_000_000)
        precondition(app.controller.labels(for: id, transcript: transcript) == original, "the late answer is dropped")
        app.transcripts[id] = transcript + " 끝"
        app.controller.update(id, transcript: app.transcripts[id]!)
        try await wait("fitting an edit") { app.labels(id) != nil }
        app.transcripts[id] = transcript
        app.controller.update(id, transcript: transcript)
        precondition(app.labels(id) == original, "going back to the text brings every label back")

        // A comparison's labels show at once on the transcript it saves, and
        // give way when that isn't saved (#985).
        let chosen = transcript + " 새로"
        let ahead = await app.controller.fitAhead(id, to: chosen)!
        app.controller.showAhead(id)
        app.controller.update(id, transcript: chosen)
        precondition(!app.controller.isFitting(id) && app.controller.labels(for: id, transcript: chosen) == ahead)
        app.controller.update(id, transcript: transcript)
        precondition(app.labels(id) == original)
        // A cancelled fitting that ends last doesn't replace the newest one.
        let newestAhead = await app.controller.fitAhead(id, to: chosen)!
        let cancelled = Task { await app.controller.fitAhead(id, to: transcript + " 예전") }
        cancelled.cancel()
        _ = await cancelled.value
        app.controller.showAhead(id)
        precondition(app.controller.labels(for: id, transcript: chosen) == newestAhead)
        app.controller.update(id, transcript: transcript)
        precondition(app.labels(id) == original)
        // A correction made meanwhile isn't covered by the older ones.
        _ = await app.controller.fitAhead(id, to: chosen)
        app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") }
        app.controller.showAhead(id)
        precondition(app.labels(id)?.speaker(1)?.name == "민지", "labels that changed win")
        app.controller.edit(id, transcript: transcript) { $0.rename(1, to: nil) }
        precondition(app.labels(id) == original)

        app.controller.update(id, transcript: "")
        precondition(app.labels(id) == original, "clearing the transcript doesn't delete them")

        // Only the newest of two quick changes shows.
        let newest = transcript + " 끝"
        app.controller.update(id, transcript: transcript + " 중간")
        app.controller.update(id, transcript: newest)
        app.transcripts[id] = newest
        try await wait("newest") { app.labels(id) != nil }
        precondition(app.labels(id)?.speaker(2)?.name == "준호")
    }

    /// Holds each analysis until it's let go.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var isOpen = false
        private(set) var running = 0
        private(set) var most = 0

        func open() { lock.withLock { isOpen = true } }

        func pass() async throws {
            lock.withLock {
                running += 1
                most = max(most, running)
            }
            defer { lock.withLock { running -= 1 } }
            while !lock.withLock({ isOpen }) { try await Task.sleep(nanoseconds: 2_000_000) }
        }

        var started: Bool { lock.withLock { most > 0 } }
    }

    @MainActor
    static func testCancellingAndDeleting() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        let app = App(root, analyze: { _, _, _ in
            try await gate.pass()
            return timeline
        })
        let id = UUID()
        app.transcripts[id] = transcript
        app.controller.start(id)
        try await wait("start") { gate.started }
        precondition(app.audioHolds[id] == 1)
        app.controller.cancel(id)
        precondition(!app.controller.isBusy(id) && app.controller.notices[id] == nil)
        try await wait("release") { app.audioHolds[id] == 0 }
        precondition(app.labels(id) == nil && app.controller.notices[id] == nil, "cancelling isn't a failure")

        // Started again right away, then the note is deleted while it runs.
        app.controller.start(id)
        app.transcripts[id] = nil
        gate.open()
        try await wait("end") { !app.controller.isBusy(id) }
        precondition(SpeakerLabelStore(directory: root.appendingPathComponent("Notes")).load(id)?.labels == nil,
                     "a deleted note gets no labels")

        app.transcripts[id] = transcript
        app.controller.start(id)
        try await wait("labels") { !app.controller.isBusy(id) }
        precondition(app.labels(id) != nil)
        app.controller.forget(id)
        precondition(app.labels(id) == nil)
        precondition(SpeakerLabelStore(directory: root.appendingPathComponent("Notes")).load(id)?.labels == nil,
                     "the file goes with the note")
    }

    @MainActor
    static func testFailureAndSingleSpeaker() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let failing = App(root, analyze: { _, _, _ in throw SpeakerLabelRuntimeError.failed })
        failing.transcripts[id] = transcript
        failing.controller.start(id)
        try await wait("failure") { !failing.controller.isBusy(id) }
        precondition(failing.controller.notices[id] == .failed && failing.labels(id) == nil)
        failing.controller.dismissNotice(id)
        precondition(failing.controller.notices[id] == nil)

        failing.hasAudio = false
        failing.controller.start(id)
        try await wait("no audio") { !failing.controller.isBusy(id) }
        precondition(failing.controller.notices[id] == .failed)

        let alone = App(root, analyze: { _, _, _ in
            .init(duration: 3, segments: [.init(start: 0, end: 3, speaker: 0)], words: [])
        })
        alone.transcripts[id] = transcript
        alone.controller.start(id)
        try await wait("single") { !alone.controller.isBusy(id) }
        precondition(alone.controller.notices[id] == .singleSpeaker && !alone.controller.hasLabels(id))
    }

    @MainActor
    static func testOneNoteAtATime() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        let app = App(root, analyze: { _, _, _ in
            try await gate.pass()
            return timeline
        })
        let ids = [UUID(), UUID(), UUID()]
        for id in ids {
            app.transcripts[id] = transcript
            app.controller.start(id)
        }
        try await wait("start") { gate.started }
        app.controller.cancel(ids[1])
        gate.open()
        try await wait("all") { app.controller.work.isEmpty }
        precondition(gate.most == 1, "\(gate.most) ran at once")
        precondition(app.labels(ids[0]) != nil && app.labels(ids[1]) == nil && app.labels(ids[2]) != nil)
    }

    @MainActor
    static func testCancellingADownload() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = App(root)
        let remote = UUID(), here = UUID()
        app.transcripts = [remote: transcript, here: transcript]
        app.downloads = [remote]
        app.controller.start(remote)
        try await wait("download") { app.audioHolds[remote] == 1 }
        app.controller.cancel(remote)
        precondition(app.cancelledDownloads == [remote], "its download stops with it")
        app.controller.start(here)
        try await wait("the next note") { !app.controller.isBusy(here) }
        precondition(app.labels(here) != nil)

        // The player's own download goes on.
        app.isDownloadingForPlayer = true
        app.downloads = [remote]
        app.controller.start(remote)
        try await wait("download") { app.audioHolds[remote] == 1 }
        app.controller.cancel(remote)
        precondition(app.cancelledDownloads == [remote])
        app.downloads = []
        try await wait("release") { app.audioHolds[remote] == 0 }
    }

    @MainActor
    static func testFindingSpeakersAgainEndsUndo() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        guard let undo = app.controller.edit(id, transcript: transcript, { $0.merge(2, into: 1) }) else {
            preconditionFailure("merged")
        }
        app.controller.start(id)
        try await wait("again") { !app.controller.isBusy(id) }
        app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") }
        app.controller.restore(undo, for: id, transcript: transcript)
        precondition(app.labels(id)?.speaker(1)?.name == "민지", "an earlier run's undo doesn't replace new labels")

        // A summary right after the transcript changed still gets the names.
        let changed = transcript + " 끝이에요"
        let fitted = await app.controller.fittedLabels(for: id, transcript: changed)
        precondition(fitted?.transcript == changed && fitted?.speaker(1)?.name == "민지")
        let none = await app.controller.fittedLabels(for: UUID(), transcript: changed)
        precondition(none == nil)
    }

    @MainActor
    static func testSummaryNames() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID()
        let app = App(root)
        app.transcripts[id] = transcript
        app.controller.start(id)
        try await wait("labels") { !app.controller.isBusy(id) }
        precondition(!app.controller.summarySpeakersChanged(id, transcript: transcript), "no summary used the names")
        app.controller.summaryMade(id, speakers: app.labels(id)!.summarySpeakers)
        precondition(!app.controller.summarySpeakersChanged(id, transcript: transcript))
        app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") }
        precondition(app.controller.summarySpeakersChanged(id, transcript: transcript))
        app.controller.acceptSummarySpeakers(id, transcript: transcript)
        precondition(!app.controller.summarySpeakersChanged(id, transcript: transcript))
    }

    @MainActor
    static func labelled(_ root: URL) async throws -> (App, UUID) {
        let id = UUID()
        let app = App(root)
        app.transcripts[id] = transcript
        app.controller.start(id)
        try await wait("labels") { !app.controller.isBusy(id) }
        return (app, id)
    }

    @MainActor
    static func testTypingInTurns() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        let turns = app.labels(id)!.turns.map(\.id)
        let typed = app.controller.type("네 저는 목요일까지 할게요", in: turns[1], of: id, transcript: transcript)
        precondition(typed == transcript.replacingOccurrences(of: "금요일", with: "목요일"))
        app.transcripts[id] = typed
        precondition(app.labels(id)?.turns.map(\.id) == turns)
        precondition(app.controller.type("네 저는 목요일까지 할게요", in: turns[1], of: id, transcript: typed!) == nil,
                     "nothing to save")

        // The transcript was replaced while something typed waited.
        precondition(app.controller.type("옛 글", in: turns[0], of: id, transcript: "다른 기기에서 온 새 글") == nil,
                     "what was typed in the old transcript never replaces the new one")

        // Every turn cleared: the labels go, and the note can have new ones.
        var text = typed!
        while let turn = app.controller.labels(for: id, transcript: text)?.turns.first {
            text = app.controller.type("", in: turn.id, of: id, transcript: text)!
        }
        precondition(text.trimmingCharacters(in: .whitespaces).isEmpty && !app.controller.hasLabels(id))
        precondition(SpeakerLabelStore(directory: root.appendingPathComponent("Notes")).load(id)?.labels == nil)
    }

    @MainActor
    static func testUndoAfterTyping() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        app.controller.summaryMade(id, speakers: ["화자 1"])
        guard let before = app.controller.edit(id, transcript: transcript, { $0.rename(1, to: "민지") }) else {
            preconditionFailure("renamed")
        }
        app.controller.summaryMade(id, speakers: ["민지"])
        let turn = app.labels(id)!.turns[1].id
        let typed = app.controller.type("네 저는 목요일까지 할게요", in: turn, of: id, transcript: transcript)!
        app.transcripts[id] = typed

        app.controller.restore(before, for: id, transcript: typed)
        precondition(app.labels(id)?.speaker(1)?.name == "민지", "the labels on screen stay until the others fit")
        try await wait("undo") { app.labels(id)?.speaker(1)?.name == nil }
        precondition(app.labels(id)?.transcript == typed, "what was typed stays")
        precondition(app.controller.summarySpeakersChanged(id, transcript: typed),
                     "the summary still says the name that was undone")
    }

    @MainActor
    static func testHiding() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        precondition(app.controller.hiddenSpeakerCount(id) == nil)
        app.controller.setHidden(true, for: id)
        precondition(app.controller.hiddenSpeakerCount(id) == 2 && app.labels(id)?.isHidden == true)
        let typed = transcript + " 끝"
        app.controller.update(id, transcript: typed)
        precondition(app.controller.hiddenSpeakerCount(id) == 2, "the row stays while labels are fitted")
        app.transcripts[id] = typed
        try await wait("fitting") { app.labels(id) != nil }
        precondition(app.labels(id)?.isHidden == true)
        app.controller.setHidden(false, for: id)
        precondition(app.labels(id)?.isHidden == false)

        // Undoing a correction made before they were hidden keeps them
        // hidden (#977), also when the text changed in between.
        let undo = app.controller.edit(id, transcript: typed) { $0.rename(1, to: "민지") }!
        app.controller.setHidden(true, for: id)
        app.controller.restore(undo, for: id, transcript: typed)
        // The saved labels are for the earlier text, so they're fitted first.
        try await wait("the undo") { app.labels(id).map { $0.speaker(1)?.name == nil } ?? false }
        precondition(app.labels(id)?.isHidden == true && app.controller.hiddenSpeakerCount(id) == 2, "still hidden")
        let edited = typed + " 이제"
        app.transcripts[id] = edited
        app.controller.setHidden(false, for: id)
        app.controller.update(id, transcript: edited)
        try await wait("fitting the edit") { app.labels(id) != nil }
        let later = app.controller.edit(id, transcript: edited) { $0.rename(2, to: "준호") }!
        app.controller.setHidden(true, for: id)
        app.transcripts[id] = edited + " 끝"
        app.controller.restore(later, for: id, transcript: edited + " 끝")
        app.controller.update(id, transcript: edited + " 끝")
        try await wait("the fitted undo") { app.labels(id).map { $0.speaker(2)?.name == nil } ?? false }
        precondition(app.labels(id)?.isHidden == true)
    }

    /// MCP `get_note` reads them for a note that isn't open (#973).
    @MainActor
    static func testShownLabelsForANoteNotOnScreen() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        let other = App(root)
        precondition(other.controller.shownLabels(for: id, transcript: transcript)?.turns.count == 3,
                     "read from the saved file")
        let edited = transcript + " 끝"
        precondition(other.controller.shownLabels(for: id, transcript: edited)?.fits(edited) == true,
                     "fitted to a transcript changed since they were saved")
        precondition(other.controller.shownLabels(for: UUID(), transcript: transcript) == nil, "none for another note")
        app.controller.setHidden(true, for: id)
        precondition(app.controller.shownLabels(for: id, transcript: transcript) == nil, "none while hidden")
        precondition(App(root).controller.shownLabels(for: id, transcript: transcript) == nil,
                     "hidden is saved too")
    }

    @MainActor
    static func testDeletingLabels() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        app.controller.setHidden(true, for: id)
        app.controller.removeLabels(id)
        precondition(app.labels(id) == nil && app.controller.hiddenSpeakerCount(id) == nil)
        precondition(app.transcripts[id] == transcript, "The transcript stays")
        precondition(App(root).labels(id) == nil, "The saved labels are gone too")
        app.controller.start(id)
        try await wait("labelling again") { app.labels(id) != nil }
        precondition(app.labels(id)?.isHidden == false)
        precondition(!app.controller.summarySpeakersChanged(id, transcript: transcript), "no summary used names")

        // A summary made with the deleted names is still out of date.
        app.controller.summaryMade(id, speakers: app.labels(id)!.summarySpeakers)
        app.controller.removeLabels(id)
        let later = App(root)
        later.transcripts[id] = transcript
        later.controller.start(id)
        try await wait("labelling after a restart") { later.labels(id) != nil }
        precondition(later.controller.summarySpeakersChanged(id, transcript: transcript))
        // One made in between, without names, isn't.
        later.controller.removeLabels(id)
        later.controller.summaryMade(id, speakers: nil)
        later.controller.start(id)
        try await wait("labelling after a plain summary") { later.labels(id) != nil }
        precondition(!later.controller.summarySpeakersChanged(id, transcript: transcript))
        // Chosen after its speakers were deleted.
        later.controller.removeLabels(id)
        later.controller.summaryMade(id, speakers: ["Mina"])
        later.controller.start(id)
        try await wait("labelling after that") { later.labels(id) != nil }
        precondition(later.controller.summarySpeakersChanged(id, transcript: transcript))

        // Clearing every turn and undoing it brings the labels back.
        let labels = later.labels(id)!
        let undo = later.controller.undoPoint(id, transcript: transcript)!
        later.controller.removeLabels(id)
        later.controller.restore(undo, for: id, transcript: transcript)
        precondition(later.labels(id) == labels)
    }

    @MainActor
    static func testLabelsFromAnotherDevice() async throws {
        let root = temporaryFolder(), otherRoot = temporaryFolder()
        defer { for url in [root, otherRoot] { try? FileManager.default.removeItem(at: url) } }
        let (app, id) = try await labelled(root)
        var changes = 0
        app.controller.host?.changed = { _ in changes += 1 }
        /// What sync does when a note arrives.
        func send(_ from: App, _ to: App) async throws {
            let theirs = NoteSpeakerRecord(data: from.controller.syncedData(id)!)!
            let merged = to.controller.syncedData(id).flatMap(NoteSpeakerRecord.init)?.merged(with: theirs) ?? theirs
            try to.controller.receive(merged.data, for: id)
            var isDone = false
            Task { @MainActor in isDone = true }
            try await wait("the reload") { isDone }
        }
        let other = App(otherRoot)
        other.transcripts[id] = transcript
        other.controller.update(id, transcript: transcript)
        try await send(app, other)
        precondition(other.labels(id) == app.labels(id) && changes == 0, "what arrives isn't sent again")

        // Corrected here, with the note open there, and an old copy back.
        let undo = other.controller.edit(id, transcript: transcript) { $0.setColor(1, to: 5) }!
        app.controller.edit(id, transcript: transcript) { $0.rename(1, to: "민지") }
        precondition(changes == 1)
        try await send(app, other)
        precondition(other.labels(id)?.speaker(1)?.name == "민지", "the later change wins")
        other.controller.restore(undo, for: id, transcript: transcript)
        precondition(other.labels(id)?.speaker(1)?.name == "민지", "undo doesn't take it away")

        // It comes with an edited transcript.
        let edited = transcript.replacingOccurrences(of: "금요일", with: "목요일")
        app.controller.update(id, transcript: edited)
        app.transcripts[id] = edited
        try await wait("fitting") { app.labels(id) != nil }
        app.controller.edit(id, transcript: edited) { $0.rename(2, to: "준호") }
        other.transcripts[id] = edited
        try await send(app, other)
        precondition(other.labels(id)?.speaker(2)?.name == "준호")

        // Typed there just as labels with new turns arrive: the text stays,
        // the received labels move to it, and nothing made from the old ones
        // replaces them.
        app.controller.start(id)
        try await wait("finding again") { !app.controller.isBusy(id) }
        app.controller.edit(id, transcript: edited) { $0.rename(1, to: "하늘") }
        let typing = NotificationCenter.default.addObserver(
            forName: SpeakerLabelController.saveTyping, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                let old = other.labels(id)!.turns[0].id
                other.transcripts[id] = other.controller.type("그럼 회의를 시작합시다", in: old, of: id, transcript: edited)
            }
        }
        precondition(other.controller.edit(id, transcript: edited) { $0.setColor(1, to: 7) } != nil)
        try other.controller.receive(app.controller.syncedData(id)!, for: id)
        precondition(other.controller.edit(id, transcript: edited) { $0.setColor(1, to: 8) } == nil)
        try await wait("the received labels") { other.labels(id)?.speaker(1)?.name == "하늘" }
        NotificationCenter.default.removeObserver(typing)
        precondition(other.labels(id)!.transcript.hasPrefix("그럼 회의를 시작합시다"))
        precondition(other.labels(id)?.turns.last?.id == app.labels(id)?.turns.last?.id)
        precondition(other.controller.syncedData(id) == app.controller.syncedData(id))

        // The text changed outside the turns: what's saved follows it.
        other.controller.noteSaved(id)
        let follows = { NoteSpeakerRecord(data: other.controller.syncedData(id)!)?.labels?.transcript == other.transcripts[id] }
        try await wait("saving for the new text") { follows() }
        let full = other.labels(id)!
        other.transcripts[id] = ""
        other.controller.noteSaved(id)
        try await wait("a cleared note") { !other.controller.hasLabels(id) }
        precondition(!String(decoding: other.controller.syncedData(id)!, as: UTF8.self).contains("회의"))
        other.transcripts[id] = full.transcript
        other.controller.noteSaved(id)
        try await wait("undoing that") { other.controller.hasLabels(id) }
        precondition(follows())

        app.controller.removeLabels(id)
        try await send(other, app)
        precondition(app.labels(id) == nil, "an old copy doesn't bring deleted ones back")
        try await send(app, other)
        precondition(other.labels(id) == nil && !other.controller.hasLabels(id))
    }

    /// A full or read-only disk (#966): the labels on screen stay as they
    /// are saved, and the person is told.
    @MainActor
    static func testFailedSaves() async throws {
        let root = temporaryFolder()
        let notes = root.appendingPathComponent(SpeakerLabelController.notesFolderName)
        func lock(_ locked: Bool) {
            try! FileManager.default.setAttributes([.posixPermissions: locked ? 0o500 : 0o700], ofItemAtPath: notes.path)
        }
        let (app, id) = try await labelled(root)
        defer {
            lock(false)
            try? FileManager.default.removeItem(at: root)
        }
        let labels = app.labels(id)!
        lock(true)
        precondition(app.controller.edit(id, transcript: transcript) { $0.rename(labels.speakers[0].id, to: "Mina") } == nil)
        precondition(app.labels(id) == labels && app.controller.failedChanges[id] == .init(failure: .save, count: 1))
        app.controller.setHidden(true, for: id)
        precondition(app.controller.hiddenSpeakerCount(id) == nil && app.controller.failedChanges[id]?.count == 2)
        precondition(!app.controller.removeLabels(id) && app.labels(id) == labels)
        precondition(app.controller.failedChanges[id] == .init(failure: .delete, count: 3))
        // What was typed belongs to the note, so it's kept, and the saved
        // labels move to it.
        let typed = app.controller.type("그럼 시작할게요", in: labels.turns[0].id, of: id, transcript: transcript)!
        app.transcripts[id] = typed
        precondition(app.labels(id)?.turns[0].id == labels.turns[0].id && app.controller.failedChanges[id]?.count == 3)
        let later = App(root)
        later.transcripts[id] = typed
        later.controller.update(id, transcript: typed)
        try await wait("fitting the saved labels") { later.labels(id) != nil }
        // New speakers that can't be saved.
        app.controller.start(id)
        try await wait("a failed run") { app.controller.notices[id] == .failed }

        lock(false)
        precondition(app.controller.edit(id, transcript: typed) { $0.rename(labels.speakers[0].id, to: "Mina") } != nil)
        precondition(app.controller.removeLabels(id) && app.labels(id) == nil)
        precondition(app.controller.removeLabels(id), "none to delete")
    }

    static func file(_ path: String, _ text: String) -> (SpeakerLabelModelFile, Data) {
        let data = Data(text.utf8)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return (.init(source: .speaker, remotePath: path, path: path, bytes: Int64(data.count), sha256: hash), data)
    }

    final class Downloads: @unchecked Sendable {
        private let lock = NSLock()
        private var contents: [String: Data]
        private var requested: [String] = []

        init(_ contents: [String: Data]) { self.contents = contents }

        var requests: [String] { lock.withLock { requested } }
        func set(_ path: String, _ data: Data?) { lock.withLock { contents[path] = data } }

        func fetch(_ source: URL, _ destination: URL, _ progress: (Int64) -> Void) throws {
            let path = source.lastPathComponent
            let data = lock.withLock {
                requested.append(path)
                return contents[path]
            }
            guard let data else { throw URLError(.notConnectedToInternet) }
            progress(Int64(data.count))
            try data.write(to: destination)
        }
    }

    @MainActor
    static func testModelDownload() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (first, firstData) = file("speaker/a.bin", "synthetic one")
        let (second, secondData) = file("words/nested/b.bin", "synthetic two")
        let downloads = Downloads(["a.bin": firstData])
        let store = SpeakerLabelModelStore(rootDirectory: root, files: [first, second])
        let installer = SpeakerLabelModelInstaller(store: store) { try downloads.fetch($0, $1, $2) }

        do {
            try await installer.install { _ in }
            preconditionFailure("the second file can't be downloaded")
        } catch { precondition(error as? SpeakerLabelModelInstallError == .download) }
        precondition(!store.isInstalled, "half a model isn't installed")

        downloads.set("b.bin", Data("synthetic 2wo".utf8))
        do {
            try await installer.install { _ in }
            preconditionFailure("a changed file is refused")
        } catch { precondition(error as? SpeakerLabelModelInstallError == .verification) }
        precondition(!store.isInstalled)

        downloads.set("b.bin", secondData)
        try await installer.install { _ in }
        precondition(store.isInstalled && !FileManager.default.fileExists(atPath: store.partialDirectory.path))
        precondition(downloads.requests.filter { $0 == "a.bin" }.count == 1, "a checked file isn't downloaded again")
        precondition(first.downloadURL.absoluteString.contains(SpeakerLabelModelFile.Source.speaker.revision))

        try store.delete()
        precondition(!store.isInstalled)

        // The shipped list: unique places, real checksums.
        let files = SpeakerLabelModel.files
        precondition(Set(files.map(\.path)).count == files.count)
        precondition(files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 && !$0.path.contains("..") })
        precondition(SpeakerLabelModel.totalBytes > 700_000_000)
    }

    @MainActor
    static func testDownloadThenLabel() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, data) = file("speaker/a.bin", "synthetic")
        let downloads = Downloads([:])
        let app = App(root, files: [model], download: { try downloads.fetch($0, $1, $2) })
        let id = UUID()
        app.transcripts[id] = transcript
        precondition(app.controller.model == .notInstalled)
        app.controller.start(id)
        precondition(app.controller.isWaitingForModel(id))
        try await wait("failed download") { !app.controller.isBusy(id) }
        precondition(app.controller.notices[id] == .modelDownloadFailed(.download))
        precondition(app.controller.modelError == .download && app.controller.model == .notInstalled)
        precondition(app.controller.hasPartialModel, "the next try continues from it")
        app.controller.deleteModel()
        precondition(!app.controller.hasPartialModel && app.controller.modelError == nil)

        downloads.set("a.bin", data)
        app.controller.start(id)
        try await wait("labels") { !app.controller.isBusy(id) }
        precondition(app.controller.model == .installed && app.labels(id) != nil, "labelling follows the download")
        app.controller.deleteModel()
        precondition(app.controller.model == .notInstalled && app.labels(id) != nil, "labels outlive the model")

        // Cancelling leaves nothing behind.
        let slow = App(root, files: [model], download: { _, destination, _ in
            try data.write(to: destination)
            try await Task.sleep(nanoseconds: 60_000_000_000)
        })
        slow.controller.installModel()
        let partial = SpeakerLabelModelStore(rootDirectory: root.appendingPathComponent("Models"), files: [model])
        try await wait("download") {
            FileManager.default.fileExists(atPath: partial.partialDirectory.appendingPathComponent("speaker/a.bin").path)
        }
        slow.controller.cancelModelInstall()
        try await wait("cancel") { slow.controller.model == .notInstalled }
        precondition(!partial.hasPartial && slow.controller.modelError == nil)
    }

    @MainActor
    static func testCancellingTheWaitForTheModel() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (model, data) = file("speaker/a.bin", "synthetic")
        let gate = DownloadGate()
        let app = App(root, files: [model], download: { _, destination, _ in
            // Like hashing a large file, the first one doesn't notice a cancel.
            await gate.pass()
            try data.write(to: destination)
        })
        let first = UUID(), second = UUID()
        for id in [first, second] { app.transcripts[id] = transcript }

        // The download goes on for another note, and ends with the last one.
        app.controller.start(first)
        app.controller.start(second)
        try await wait("download") { gate.count == 1 }
        app.controller.cancel(first)
        precondition(app.controller.isWaitingForModel(second))
        app.controller.cancel(second)
        precondition(app.controller.work.isEmpty)

        // Asked for again before the cancelled download has ended.
        app.controller.start(first)
        gate.open()
        try await wait("labels") { !app.controller.isBusy(first) }
        precondition(app.labels(first) != nil && app.labels(second) == nil, "the new request isn't dropped")
        precondition(gate.count == 2, "the cancelled download ended")

        // Cancelled in Settings while an earlier cancel still winds down.
        app.controller.deleteModel()
        gate.close()
        app.controller.start(second)
        try await wait("another download") { gate.count == 3 }
        app.controller.cancel(second)
        app.controller.start(second)
        app.controller.cancelModelInstall()
        gate.open()
        try await wait("cancel") { app.controller.model == .notInstalled }
        try await Task.sleep(nanoseconds: 30_000_000)
        precondition(app.controller.work.isEmpty && gate.count == 3, "no download starts again")

        // Speakers turned off in Settings meanwhile.
        gate.close()
        app.controller.start(second)
        try await wait("a download for a note") { gate.count == 4 }
        app.controller.cancelWaiting()
        gate.open()
        try await wait("end") { app.controller.model == .notInstalled }
        precondition(app.controller.work.isEmpty && app.labels(second) == nil)

        // One started in Settings isn't a note's to cancel.
        gate.close()
        app.controller.installModel()
        app.controller.start(second)
        app.controller.cancel(second)
        gate.open()
        try await wait("install") { app.controller.model == .installed }
    }

    @MainActor
    final class DownloadGate {
        private(set) var count = 0
        private var isOpen = false
        func open() { isOpen = true }
        func close() { isOpen = false }
        func pass() async {
            count += 1
            while !isOpen { try? await Task.sleep(nanoseconds: 2_000_000); await Task.yield() }
        }
    }

    @MainActor
    static func testTypingIsSavedBeforeNewLabels() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let (app, id) = try await labelled(root)
        let turn = app.labels(id)!.turns[0].id
        // As a turn on screen does with what was typed in it.
        var typed: String? = ""
        let observer = NotificationCenter.default.addObserver(
            forName: SpeakerLabelController.saveTyping, object: nil, queue: nil
        ) { notification in
            let noteID = notification.object as? UUID
            MainActor.assumeIsolated {
                precondition(noteID == id, "only the note's own turns save")
                guard let text = typed else { return }
                typed = nil
                app.transcripts[id] = app.controller.type(text, in: turn, of: id, transcript: transcript)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        app.controller.start(id)
        try await wait("labelling again") { !app.controller.isBusy(id) }
        precondition(typed == nil && app.transcripts[id] != nil && app.transcripts[id] != transcript,
                     "a turn left empty stays deleted")
    }

    @MainActor
    static func testTextThatDoesNotMatch() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = App(root)
        let id = UUID()
        app.transcripts[id] = "Это совсем другой текст на другом языке"
        app.controller.start(id)
        try await wait("end") { !app.controller.isBusy(id) }
        precondition(app.labels(id) == nil && app.controller.notices[id] == .failed, "no guessed labels")
    }

    /// A cancelled note whose recording someone else downloads doesn't hold up
    /// the next one.
    @MainActor
    static func testCancelledNoteLeavesTheLine() async throws {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let app = App(root)
        let slow = UUID(), ready = UUID()
        for id in [slow, ready] { app.transcripts[id] = transcript }
        app.downloads = [slow]
        app.isDownloadingForPlayer = true
        app.controller.start(slow)
        try await wait("start") { app.audioHolds[slow] == 1 }
        app.controller.start(ready)
        app.controller.cancel(slow)
        try await wait("the next note") { app.labels(ready) != nil }
        precondition(app.downloads == [slow] && app.cancelledDownloads.isEmpty, "the player's download goes on")
        app.downloads = []
        try await wait("the player's download") { app.audioRequests == 0 }

        // Cancelled right away, before its download was asked for.
        app.isDownloadingForPlayer = false
        let asked = app.audioAsked
        app.controller.start(slow)
        app.controller.cancel(slow)
        try await Task.sleep(nanoseconds: 30_000_000)
        precondition(app.audioAsked == asked, "nothing is downloaded")
    }

    static func testStore() {
        let root = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SpeakerLabelStore(directory: root)
        guard case .labels(let labels) = NoteSpeakerLabels.make(transcript: transcript, timeline: timeline) else {
            preconditionFailure("no labels")
        }
        let kept = UUID(), gone = UUID(), broken = UUID()
        try! store.save(.init(labels: labels, at: Date()), for: kept)
        try! store.save(.init(labels: labels, at: Date()), for: gone)
        try! Data("{}".utf8).write(to: root.appendingPathComponent("\(broken.uuidString).json"))
        try! Data().write(to: root.appendingPathComponent("other.json"))
        precondition(store.load(broken)?.labels == nil)
        store.sweep(keeping: [kept], savedBefore: Date().addingTimeInterval(-60))
        precondition(store.load(gone) != nil, "a file newer than the list of notes stays")
        store.sweep(keeping: [kept], savedBefore: Date().addingTimeInterval(60))
        precondition(store.load(kept) != nil && store.load(gone) == nil)
        precondition(FileManager.default.fileExists(atPath: root.appendingPathComponent("other.json").path),
                     "only note files are swept")
    }

    /// The cuts and the word-time check both apps run (#190).
    static func testPipelineRules() {
        let rate = SpeakerPipelineRules.sampleRate
        precondition(SpeakerPipelineRules.windows([]).isEmpty)
        precondition(SpeakerPipelineRules.windows([Float](repeating: 0.5, count: 90 * rate)) == [0..<(90 * rate)],
                     "a short recording is one window")
        // Loud everywhere but a quiet tenth of a second 115 s in.
        var audio = [Float](repeating: 0.5, count: 300 * rate)
        let quiet = 115 * rate
        for index in quiet..<(quiet + rate / 10) { audio[index] = 0 }
        let windows = SpeakerPipelineRules.windows(audio)
        precondition(windows.first == 0..<(quiet + rate / 20), "cut in the quiet part of the last ten seconds")
        precondition(windows.allSatisfy { $0.count <= 120 * rate }, "no window longer than two minutes")
        precondition(windows.last?.upperBound == audio.count && zip(windows, windows.dropFirst()).allSatisfy {
            $0.upperBound == $1.lowerBound
        }, "the windows cover the recording without gaps")

        precondition(SpeakerPipelineRules.letters("안녕, 3 people!") == 9)
        precondition(SpeakerPipelineRules.hasEnoughWordTimes(recognizedLetters: 100, timedLetters: 80))
        precondition(!SpeakerPipelineRules.hasEnoughWordTimes(recognizedLetters: 100, timedLetters: 79))
        precondition(SpeakerPipelineRules.hasEnoughWordTimes(recognizedLetters: 0, timedLetters: 0))
    }

    static func testHelperProgress() {
        precondition(SpeakerPipelineRules.modelLanguage("ko") == "ko")
        precondition(SpeakerPipelineRules.modelLanguage("zh-Hans") == "zh" && SpeakerPipelineRules.modelLanguage("zh_TW") == "zh")
        precondition(SpeakerPipelineRules.modelLanguage("auto") == nil && SpeakerPipelineRules.modelLanguage("") == nil)
        precondition(SpeakerPipelineRules.modelLanguage(nil) == nil)
        precondition(["ko", "en-US", "zh-Hans", "auto", nil].allSatisfy { SpeakerPipelineRules.supports(language: $0) })
        precondition(["ru", "he", "th-TH"].allSatisfy { !SpeakerPipelineRules.supports(language: $0) })
        precondition(SpeakerLabelRuntime.progress(inLine: "progress 0.250") == 0.25)
        for line in ["progress", "progress x", "progress 2", "error audio", ""] {
            precondition(SpeakerLabelRuntime.progress(inLine: line) == nil, line)
        }
    }
}
