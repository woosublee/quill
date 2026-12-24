import Foundation
import QuillNoteSyncCore

/// An in-memory Drive `appDataFolder`: files, versions, and a changes
/// feed, answering the requests `NoteSyncDriveAPI` makes.
final class FakeDrive: NoteSyncDriveTransport, @unchecked Sendable {
    struct File {
        var name: String
        var properties: [String: String]
        var content: Data
        var version: Int64
    }

    private let lock = NSLock()
    private(set) var files: [String: File] = [:]
    /// The changes feed: each entry is a file ID that changed or went.
    private var log: [String] = []
    private var nextID = 100
    var offline = false
    var refuseTokens = false
    var expiredTokens: Set<String> = []
    var storageFull = false
    /// Runs once, just before the next update is applied (a race).
    var beforeUpdate: (() -> Void)?
    /// Runs once, just before the next create is applied.
    var beforeCreate: (() -> Void)?
    /// Runs before every delete is applied.
    var beforeDelete: (() -> Void)?
    /// Lists at most this many files a page, as Drive pages them.
    var pageLimit: Int?
    private(set) var requests: [String] = []
    /// Resumable uploads under way: the new file's name, properties, size,
    /// and the bytes Drive has so far.
    private var sessions: [String: (name: String, properties: [String: String], total: Int, data: Data)] = [:]
    /// Goes offline once this many chunks went through (a cut-off upload).
    var offlineAfterChunks: Int?
    private var chunks = 0
    /// Runs before every chunk, with the lock released.
    var beforeChunk: (() -> Void)?
    /// Files a search doesn't see yet (just written).
    var hiddenFromSearch: Set<String> = []
    /// A ranged download after the first piece answers with the whole file.
    var wholeFileAfterFirstPiece = false
    private var pieces = 0

    func put(_ name: String, content: Data, properties: [String: String] = [:], id: String? = nil) -> String {
        lock.withLock {
            let fileID = id ?? newID()
            files[fileID] = File(name: name, properties: properties, content: content, version: 1)
            log.append(fileID)
            return fileID
        }
    }

    func change(_ fileID: String, content: Data) {
        lock.withLock {
            files[fileID]?.content = content
            files[fileID]?.version += 1
            log.append(fileID)
        }
    }

    func remove(_ fileID: String) {
        lock.withLock {
            files[fileID] = nil
            log.append(fileID)
        }
    }

    private func newID() -> String {
        nextID += 1
        return "f\(nextID)"
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try lock.withLock { () throws -> (Data, HTTPURLResponse) in
            if offline { throw URLError(.notConnectedToInternet) }
            let url = request.url!
            if url.host == "upload.fake" {
                if let hook = beforeChunk, request.httpBody?.isEmpty == false {
                    lock.unlock()
                    hook()
                    lock.lock()
                }
                return try chunk(request, url)
            }
            let method = request.httpMethod ?? "GET"
            requests.append("\(method) \(url.path)")
            let token = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if expiredTokens.contains(token) { return reply(401, ["error": ["code": 401, "errors": [["reason": "authError"]]]], url) }
            let query = Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
            let path = url.path
            switch (method, path) {
            case ("GET", "/drive/v3/changes/startPageToken"):
                return reply(200, ["startPageToken": String(log.count)], url)
            case ("GET", "/drive/v3/changes"):
                guard let start = Int(query["pageToken"] ?? ""), start <= log.count else {
                    return reply(400, ["error": ["errors": [["reason": "invalid", "location": "pageToken"]]]], url)
                }
                let ids = Array(log[start...])
                var seen = Set<String>()
                var changes: [[String: Any]] = []
                for id in ids.reversed() where seen.insert(id).inserted {
                    if let file = files[id] {
                        changes.insert(["fileId": id, "removed": false, "file": json(id, file)], at: 0)
                    } else {
                        changes.insert(["fileId": id, "removed": true], at: 0)
                    }
                }
                return reply(200, ["changes": changes, "newStartPageToken": String(log.count)], url)
            case ("GET", "/drive/v3/files"):
                var list = files.sorted { $0.key < $1.key }.filter { !hiddenFromSearch.contains($0.value.name) }
                if let q = query["q"], q.hasPrefix("name = '") {
                    let name = String(q.dropFirst("name = '".count).prefix { $0 != "'" })
                    list = list.filter { $0.value.name == name }
                }
                guard let limit = pageLimit else {
                    return reply(200, ["files": list.map { json($0.key, $0.value) }], url)
                }
                let start = Int(query["pageToken"] ?? "") ?? 0
                let page = Array(list.dropFirst(start).prefix(limit))
                var body: [String: Any] = ["files": page.map { json($0.key, $0.value) }]
                if start + limit < list.count { body["nextPageToken"] = String(start + limit) }
                return reply(200, body, url)
            case ("POST", "/upload/drive/v3/files") where query["uploadType"] == "resumable":
                if storageFull { return reply(403, ["error": ["errors": [["reason": "storageQuotaExceeded"]]]], url) }
                let metadata = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
                let session = "s\(sessions.count + 1)"
                sessions[session] = (
                    metadata["name"] as! String,
                    metadata["appProperties"] as? [String: String] ?? [:],
                    Int(request.value(forHTTPHeaderField: "X-Upload-Content-Length")!)!,
                    Data()
                )
                return (Data(), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Location": "https://upload.fake/\(session)"])!)
            case ("POST", "/upload/drive/v3/files"):
                if storageFull { return reply(403, ["error": ["errors": [["reason": "storageQuotaExceeded"]]]], url) }
                if let race = beforeCreate {
                    beforeCreate = nil
                    lock.unlock()
                    race()
                    lock.lock()
                }
                let (metadata, content) = parseMultipart(request)
                let id = newID()
                files[id] = File(name: metadata["name"] as! String, properties: metadata["appProperties"] as? [String: String] ?? [:], content: content, version: 1)
                log.append(id)
                return reply(200, json(id, files[id]!), url)
            default:
                break
            }
            let parts = path.split(separator: "/")
            guard let id = parts.last.map(String.init), files[id] != nil else {
                return reply(404, ["error": ["errors": [["reason": "notFound"]]]], url)
            }
            switch method {
            case "GET" where query["alt"] == "media":
                let content = files[id]!.content
                pieces += 1
                if wholeFileAfterFirstPiece && pieces > 1 {
                    return (content, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                guard let range = request.value(forHTTPHeaderField: "Range") else {
                    return (content, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                let bounds = range.dropFirst("bytes=".count).split(separator: "-").map { Int($0)! }
                let end = min(bounds[1] + 1, content.count)
                return (
                    content.subdata(in: bounds[0]..<end),
                    HTTPURLResponse(url: url, statusCode: 206, httpVersion: nil, headerFields: ["Content-Range": "bytes \(bounds[0])-\(end - 1)/\(content.count)"])!
                )
            case "GET":
                return reply(200, json(id, files[id]!), url)
            case "PATCH":
                if let race = beforeUpdate {
                    beforeUpdate = nil
                    lock.unlock()
                    race()
                    lock.lock()
                }
                let (metadata, content) = parseMultipart(request)
                files[id]!.content = content
                files[id]!.properties = metadata["appProperties"] as? [String: String] ?? files[id]!.properties
                files[id]!.version += 1
                log.append(id)
                return reply(200, json(id, files[id]!), url)
            case "DELETE":
                if let hook = beforeDelete {
                    lock.unlock()
                    hook()
                    lock.lock()
                    if offline { throw URLError(.notConnectedToInternet) }
                }
                files[id] = nil
                log.append(id)
                return (Data(), HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: nil)!)
            default:
                return reply(400, [:], url)
            }
        }
    }

    /// A chunk of a resumable upload (lock held).
    private func chunk(_ request: URLRequest, _ url: URL) throws -> (Data, HTTPURLResponse) {
        let session = String(url.path.dropFirst())
        guard var upload = sessions[session] else { return reply(404, ["error": ["errors": [["reason": "notFound"]]]], url) }
        let body = request.httpBody ?? Data()
        if !body.isEmpty {
            if let limit = offlineAfterChunks, chunks >= limit { throw URLError(.networkConnectionLost) }
            chunks += 1
            let range = request.value(forHTTPHeaderField: "Content-Range")!
            let start = Int(range.dropFirst("bytes ".count).prefix { $0 != "-" })!
            precondition(start == upload.data.count, "chunks arrive in order")
            upload.data.append(body)
            sessions[session] = upload
        }
        requests.append("PUT chunk")
        guard upload.data.count == upload.total else {
            return (Data(), HTTPURLResponse(url: url, statusCode: 308, httpVersion: nil, headerFields: upload.data.isEmpty ? [:] : ["Range": "bytes=0-\(upload.data.count - 1)"])!)
        }
        sessions[session] = nil
        let id = newID()
        files[id] = File(name: upload.name, properties: upload.properties, content: upload.data, version: 1)
        log.append(id)
        return reply(200, json(id, files[id]!), url)
    }

    private func json(_ id: String, _ file: File) -> [String: Any] {
        [
            "id": id, "name": file.name, "appProperties": file.properties, "version": String(file.version),
            "modifiedTime": "2027-01-0\(min(file.version, 9))T00:00:00Z",
        ]
    }

    private func reply(_ status: Int, _ object: Any, _ url: URL) -> (Data, HTTPURLResponse) {
        (try! JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func parseMultipart(_ request: URLRequest) -> ([String: Any], Data) {
        let type = request.value(forHTTPHeaderField: "Content-Type")!
        let boundary = type.components(separatedBy: "boundary=")[1]
        let body = request.httpBody!
        let separator = Data("--\(boundary)".utf8)
        var pieces: [Data] = []
        var rest = body[...]
        while let range = rest.range(of: separator) {
            pieces.append(Data(rest[..<range.lowerBound]))
            rest = rest[range.upperBound...]
        }
        func content(_ piece: Data) -> Data {
            let start = piece.range(of: Data("\r\n\r\n".utf8))!.upperBound
            return Data(piece[start..<(piece.endIndex - 2)])
        }
        let metadata = try! JSONSerialization.jsonObject(with: content(pieces[1])) as! [String: Any]
        return (metadata, content(pieces[2]))
    }
}

struct FakeTokens: NoteSyncDriveTokenProvider {
    let drive: FakeDrive
    func accessToken(forceRefresh: Bool) async throws -> String {
        if drive.refuseTokens { throw NoteSyncDriveError.signedOut }
        return forceRefresh ? "fresh" : "stale"
    }
}

/// Stands in for the coordinator: keeps notes by ID with the tag it was
/// given, merges a conflict by keeping the later `title`, and records what
/// the engine told it.
@MainActor
final class FakeSink: NoteSyncDriveEngineSink {
    var notes: [UUID: NoteSyncRecord] = [:]
    var tags: [UUID: Data] = [:]
    var fetched: [NoteSyncFetched] = []
    var deletions: [UUID] = []
    var failures: [NoteSyncSendFailure] = []
    var saved: [UUID] = []
    var deleted: [UUID] = []
    var zoneDeleted = false
    var offline = false
    /// Records fetches without applying them, to save from a stale copy.
    var ignoresFetches = false
    /// Notes whose records it can't read, as a newer version's would be.
    var skips: Set<UUID> = []
    /// Takes nothing, as a store not ready for sync does.
    var refuses = false

    func handleFetched(_ records: [NoteSyncFetched], deletions: [UUID]) -> NoteSyncDriveApplied {
        let change = take(records, deletions: deletions)
        return NoteSyncDriveApplied(changed: change.changed, skippedNotes: change.skippedNotes, notTaken: change.notTaken)
    }

    private func take(_ records: [NoteSyncFetched], deletions: [UUID]) -> NoteSyncRemoteChange {
        if refuses {
            var change = NoteSyncRemoteChange()
            change.notTaken = true
            return change
        }
        fetched += records
        self.deletions += deletions
        // Taken as the coordinator takes them, without changing the notes.
        guard !ignoresFetches else { return NoteSyncRemoteChange(changed: records.map(\.noteID)) }
        var change = NoteSyncRemoteChange()
        for record in records {
            if skips.contains(record.noteID) {
                change.skipped += 1
                change.skippedNotes.insert(record.noteID)
                continue
            }
            change.changed.append(record.noteID)
            if let note = try? NoteSyncPayload.decode(record.payload!) {
                notes[record.noteID] = note
                tags[record.noteID] = record.systemFields
            }
        }
        for id in deletions { notes[id] = nil }
        return change
    }
    /// Each time the engine began or ended work.
    var busy: [Bool] = []
    func handleEngineBusy(_ isBusy: Bool) { if busy.last != isBusy { busy.append(isBusy) } }
    /// Each count of coming notes the engine told.
    var coming: [Int] = []
    func handleNotesComing(_ ids: Set<UUID>) { coming.append(ids.count) }
    func handleFetchFinished(pending: Int) {}
    func outgoing(for id: UUID) -> NoteSyncOutgoing? {
        notes[id].map { NoteSyncOutgoing(record: $0, systemFields: tags[id]) }
    }
    func handleSaved(id: UUID, systemFields: Data) {
        saved.append(id)
        tags[id] = systemFields
    }
    func handleDeleted(id: UUID) { deleted.append(id) }
    func handleSendFailures(_ failures: [NoteSyncSendFailure]) { self.failures += failures }
    var onWentThrough: (() -> Void)?
    func handleChangesWentThrough() { onWentThrough?() }
    func handleSendApplied() {}
    func handleZoneDeleted() { zoneDeleted = true }
    func handleNetworkChange(isOnline: Bool) { offline = !isOnline }
    var tagsUnreadable = false
    func notesWithSyncTags() -> [UUID: Data]? { tagsUnreadable ? nil : tags }
    var audio: [NoteAudioPartID: NoteSyncOutgoingAudio] = [:]
    var savedParts: [NoteAudioPartID] = []
    var deletedParts: [NoteAudioPartID] = []
    var audioFailures: [NoteAudioSendFailure] = []
    func outgoingAudio(for part: NoteAudioPartID) -> NoteSyncOutgoingAudio? { audio[part] }
    func handleAudioPartSaved(_ part: NoteAudioPartID) async { savedParts.append(part) }
    func handleAudioSendFailures(_ failures: [NoteAudioSendFailure]) { audioFailures += failures }
    func handleAudioPartDeleted(_ part: NoteAudioPartID) { deletedParts.append(part) }
}

@main
struct NoteSyncDriveEngineTests {
    nonisolated(unsafe) static var failureCount = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failureCount += 1
            print("FAIL: \(message)")
        }
    }

    static func record(_ id: UUID, title: String) -> NoteSyncRecord {
        NoteSyncRecord(noteID: id, fields: ["customTitle": .string(title)], clock: .uniform(Date(timeIntervalSince1970: 1_800_000_000)), deletedAt: nil)
    }

    static func payload(_ id: UUID, title: String) -> Data {
        try! NoteSyncPayload.encode(record(id, title: title))
    }

    static func title(_ data: Data?) -> String? {
        guard let data, let record = try? NoteSyncPayload.decode(data), case .string(let title)? = record.fields["customTitle"] else { return nil }
        return title
    }

    static func stateURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("quill-drive-engine-\(UUID().uuidString).json")
    }

    @MainActor
    static func make(_ drive: FakeDrive, url: URL = stateURL()) -> (NoteSyncDriveEngine, FakeSink) {
        let engine = NoteSyncDriveEngine(stateURL: url, transport: drive, tokens: FakeTokens(drive: drive))
        let sink = FakeSink()
        engine.attach(sink: sink)
        return (engine, sink)
    }

    /// The Mac's adapter before the coordinator is attached (or after it
    /// went): nothing is taken, so the engine reads the same changes again,
    /// and the controller hears of no change.
    @MainActor
    static func testMacSinkWithoutCoordinatorTakesNothing() async {
        var heard = 0
        let sink = NoteSyncDriveCoordinatorSink(events: NoteSyncEngineEvents(remoteChange: { _ in heard += 1 }))
        let id = UUID()
        let applied = sink.handleFetched([NoteSyncFetched(noteID: id, payload: payload(id, title: "A"), systemFields: Data())], deletions: [])
        expect(applied.notTaken && heard == 0, "no coordinator takes nothing")
        expect(sink.outgoing(for: id) == nil && sink.notesWithSyncTags() == nil, "no coordinator has nothing to send")
    }

    /// A sink is held weakly, so a coordinator used as one and holding its
    /// engine isn't kept alive by it; an owned adapter is kept.
    @MainActor
    static func testSinkIsHeldWeaklyUnlessOwned() {
        let drive = FakeDrive()
        let engine = NoteSyncDriveEngine(stateURL: stateURL(), transport: drive, tokens: FakeTokens(drive: drive))
        engine.attach(sink: FakeSink())
        expect(engine.sink == nil, "a sink nothing else holds is let go")
        engine.attach(sink: NoteSyncDriveCoordinatorSink(events: NoteSyncEngineEvents(remoteChange: { _ in })), owned: true)
        expect(engine.sink is NoteSyncDriveCoordinatorSink, "an owned adapter is kept")
    }

    /// A store whose tags can't be read says nothing of whether this device
    /// synced before: no format file is written into the folder.
    @MainActor
    static func testUnreadableStoreWritesNoFormat() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        sink.tagsUnreadable = true
        let ok = await engine.run()
        expect(!ok && drive.files.isEmpty, "an unreadable store writes nothing")
    }

    /// Once everything is deleted, no run writes a new format file before
    /// the caller stops the engine.
    @MainActor
    static func testNoRunAfterDeleteAll() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        _ = try? await engine.deleteAllFromICloud()
        let a = UUID()
        sink.notes[a] = record(a, title: "A")
        engine.enqueueSaves([a])
        let ran = await engine.run()
        expect(!ran && drive.files.isEmpty, "the emptied folder stays empty")
    }

    /// A restart from nothing reads the whole folder again without
    /// stopping the engine.
    @MainActor
    static func testForgetStateReadsEverythingAgain() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        await engine.run()
        expect(engine.currentState.pageToken != nil, "a position after the first run")
        engine.forgetState()
        expect(engine.currentState.pageToken == nil && !engine.currentState.formatChecked, "everything forgotten")
        let ok = await engine.run()
        expect(ok && engine.currentState.formatChecked, "and read again")
    }

    /// A save Drive turned out not to need leaves the queue (#1033); the
    /// other waits on.
    @MainActor
    static func testCancelSavesDropsOnlyThoseNotes() {
        let (engine, _) = make(FakeDrive())
        let same = UUID(), other = UUID()
        engine.enqueueSaves([same, other])
        engine.cancelSaves([same])
        expect(engine.pendingNoteSaves() == [other], "only the other still waits")
    }

    /// Drive sends no push: every 30 seconds, in the background too (#1028).
    /// The test process is never the active app.
    @MainActor
    static func testMacWakeupsRepeatInTheBackground() async {
        expect(NoteSyncDriveEngine.fetchInterval == 30, "every 30 seconds")
        let fires = WakeupCount()
        let wakeups = NoteSyncDriveMacWakeups(interval: 0.05)
        wakeups.start { fires.add() }
        // The network monitor may add a wakeup of its own, so wait for more.
        for _ in 0..<100 where fires.count < 5 { try? await Task.sleep(nanoseconds: 50_000_000) }
        expect(fires.count >= 5, "it keeps firing while Quill isn't active")
        // The timer fires on the main queue, so none comes between these two.
        let stopped = fires.count
        wakeups.stop()
        try? await Task.sleep(nanoseconds: 300_000_000)
        expect(fires.count == stopped, "and not after it stops")
    }

    private final class WakeupCount: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    static func main() async {
        await testFirstRunWritesFormatAndReadsNotes()
        await testMacSinkWithoutCoordinatorTakesNothing()
        await testSinkIsHeldWeaklyUnlessOwned()
        await testUnreadableStoreWritesNoFormat()
        await testMacWakeupsRepeatInTheBackground()
        testCancelSavesDropsOnlyThoseNotes()
        await testNoRunAfterDeleteAll()
        await testForgetStateReadsEverythingAgain()
        await testAFailingFirstPassEnds()
        await testComingNotesAreCounted()
        await testChangesAfterFirstRun()
        await testSaveCreatesThenUpdates()
        await testConflictReportsServerCopy()
        await testSaveFindsAnotherDevicesFile()
        await testDeleteRemovesTheFile()
        await testDeleteLeftoversDeletesNotesAndRecordings()
        await testDeleteLeftoversLeavesAFolderInUse()
        await testDeleteLeftoversThatCantReachDriveFails()
        await testDeleteLeftoversKeepsNotesOfAFolderTurnedOnMeanwhile()
        await testDeleteLeftoversStopsAtTheNoteAfterTheFolderIsTurnedOn()
        await testOfflineKeepsChanges()
        await testStorageFullAndAccount()
        await testExpiredTokenRefreshesOnce()
        await testRefusedPageTokenListsAgain()
        await testDuplicatesFoldIntoSmallestID()
        await testNewerFormatStops()
        await testFolderEmptiedElsewhere()
        await testStateSurvivesRelaunch()
        await testDeleteAll()
        await testEditDuringSendIsSent()
        await testOnlineAgainClearsOffline()
        await testConcurrentRunsAllReturn()
        await testRemovalsWhileEmptiedElsewhereKeepNotes()
        await testLostStateStillSeesDeletions()
        await testOldStateFileStillReads()
        await testDeleteAllWaitsForASend()
        await testDeleteAllFailureKeepsTheQueue()
        await testChangedFormatFileIsReadAgain()
        await testLostStateWithTagsDoesNotWriteAFormat()
        await testUnmergedCopyStays()
        await testCopyThatBecameTheOnlyOneStays()
        await testReplacedInOnePageKeepsTheNote()
        await testFindReadsEveryPage()
        await testAQueuedDeleteOutlastsAMergeOfCopies()
        await testANoteBackAfterAMergeWaitedIsSaved()
        await testDeleteAllStoppedAfterTheFormatWaits()
        await testNotTakenFetchComesAgain()
        await testNotTakenDeletionComesAgain()
        await testSkippedCopyLosesItsApproval()
        await testAudioPartUploadsInChunks()
        await testADroppedStalePartIsTold()
        await testCutOffUploadIsSentAgain()
        await testPartAlreadyThereIsNotSentAgain()
        await testOnePartAPass()
        await testAudioDelete()
        await testLookUp()
        await testAllAudioPartsAndTimes()
        await testFetchAudioPart()
        await testTextGoesWhileAPartUploads()
        await testWholeFileAfterAPiece()
        await testOwnUploadFoundBeforeSearchSeesIt()
        await testStopMidUploadKeepsThePart()
        if failureCount > 0 {
            print("NoteSyncDriveEngineTests: \(failureCount) failure(s)")
            exit(1)
        }
        print("NoteSyncDriveEngineTests passed")
    }

    @MainActor
    static func testFirstRunWritesFormatAndReadsNotes() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        _ = drive.put("photo.jpg", content: Data("x".utf8))
        let (engine, sink) = make(drive)
        let ok = await engine.run()
        expect(ok, "first run succeeds")
        expect(drive.files.values.contains { $0.name == NoteSyncDriveLayout.formatFileName }, "format file written")
        expect(sink.fetched.map(\.noteID) == [a], "note read on the first run")
        expect(NoteSyncDriveFileTag.decode(sink.tags[a]) == NoteSyncDriveFileTag(fileID: fileA, version: 1), "tag names the file and version")
        expect(engine.currentState.pageToken != nil && engine.currentState.formatChecked, "token and format saved")
        expect(drive.files.values.contains { $0.name == "photo.jpg" }, "unknown files left alone")
    }

    /// A first pass that keeps failing (a newer format here) says it ended
    /// each time, so the app can offer Sync Now between tries (#1032).
    @MainActor
    static func testAFailingFirstPassEnds() async {
        let drive = FakeDrive()
        _ = drive.put(NoteSyncDriveLayout.formatFileName, content: Data(#"{"format": 99}"#.utf8))
        let (engine, sink) = make(drive)
        for tries in 1...2 {
            let ok = await engine.run()
            // The pass answers its caller just before it says it ended.
            for _ in 0..<500 where sink.busy.count < tries * 2 { try? await Task.sleep(for: .milliseconds(2)) }
            expect(!ok && sink.busy == Array(repeating: [true, false], count: tries).flatMap { $0 }, "began and ended: \(sink.busy)")
        }
        expect(!sink.offline && sink.failures.isEmpty, "nothing else tells the app")
    }

    /// Notes to read are counted from Drive's listing (#1032); what this
    /// device wrote itself, a quiet run, and a relaunch aren't coming notes.
    @MainActor
    static func testComingNotesAreCounted() async {
        let drive = FakeDrive()
        let ids = [UUID(), UUID(), UUID()]
        let files = ids.map { drive.put(NoteSyncDriveLayout.noteFileName($0), content: payload($0, title: "N")) }
        let url = stateURL()
        let (engine, sink) = make(drive, url: url)
        await engine.run()
        expect(sink.coming == [3, 2, 1, 0], "counted down as they are read: \(sink.coming)")
        sink.coming = []
        let own = UUID()
        sink.notes[own] = record(own, title: "Own")
        engine.enqueueSaves([own])
        await engine.run()
        await engine.run()
        expect(sink.saved == [own] && sink.coming.isEmpty, "this device's own save isn't coming: \(sink.coming)")
        drive.change(files[0], content: payload(ids[0], title: "Elsewhere"))
        await engine.run()
        expect(sink.coming == [1, 0], "another device's change is: \(sink.coming)")
        // The whole folder read again: every version is known.
        sink.coming = []
        engine.forgetState()
        await engine.run()
        expect(sink.coming.isEmpty, "reading again what is here isn't coming: \(sink.coming)")
        // A relaunch knows them from the store's tags.
        engine.stop(forgetState: true)
        let again = NoteSyncDriveEngine(stateURL: url, transport: drive, tokens: FakeTokens(drive: drive))
        again.attach(sink: sink)
        await again.run()
        expect(sink.coming.isEmpty, "nor after a relaunch: \(sink.coming)")
        // A read that fails doesn't leave a count behind.
        drive.change(files[1], content: payload(ids[1], title: "Again"))
        sink.refuses = true
        await again.run()
        expect(sink.coming.last == 0, "the count ends with the read")
    }

    @MainActor
    static func testChangesAfterFirstRun() async {
        let drive = FakeDrive()
        let a = UUID(), b = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        await engine.run()
        sink.fetched = []
        drive.change(fileA, content: payload(a, title: "A2"))
        _ = drive.put(NoteSyncDriveLayout.noteFileName(b), content: payload(b, title: "B"))
        await engine.run()
        expect(Set(sink.fetched.map(\.noteID)) == [a, b], "changed and new notes fetched")
        expect(title(sink.fetched.first { $0.noteID == a }?.payload) == "A2", "changed content")
        sink.fetched = []
        drive.remove(fileA)
        await engine.run()
        expect(sink.deletions == [a], "a removed file deletes its note")
        await engine.run()
        expect(sink.fetched.isEmpty && sink.deletions == [a], "nothing new on a quiet run")
    }

    @MainActor
    static func testSaveCreatesThenUpdates() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "Local")
        engine.enqueueSaves([a])
        await engine.run()
        let file = drive.files.first { $0.value.name == NoteSyncDriveLayout.noteFileName(a) }
        expect(file != nil && title(file?.value.content) == "Local", "save creates the note file")
        expect(file?.value.properties["kind"] == "note" && file?.value.properties["note"] == a.uuidString, "note properties")
        expect(sink.saved == [a], "saved reported")
        expect(engine.currentState.pendingSaves.isEmpty, "queue emptied")
        // A pass the enqueue asked for may still run; this fake replaces a
        // note with what it fetches, so the edit waits for it.
        await engine.run()
        sink.notes[a] = record(a, title: "Edited")
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files.values.filter { $0.name == NoteSyncDriveLayout.noteFileName(a) }.count == 1, "update keeps one file")
        expect(title(drive.files[file!.key]?.content) == "Edited", "update writes the content")
        expect(NoteSyncDriveFileTag.decode(sink.tags[a])?.version == 2, "new version recorded")
    }

    @MainActor
    static func testConflictReportsServerCopy() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "Server"))
        let (engine, sink) = make(drive)
        await engine.run()
        // Another device writes after this Mac read version 1, and this
        // Mac saves before it reads that change.
        drive.change(fileA, content: payload(a, title: "Elsewhere"))
        sink.ignoresFetches = true
        sink.notes[a] = record(a, title: "Here")
        engine.enqueueSaves([a])
        await engine.run()
        let conflict = sink.failures.contains {
            if case .serverChanged(let id, let payload, let fields) = $0 {
                return id == a && title(payload) == "Elsewhere" && NoteSyncDriveFileTag.decode(fields)?.version == 2
            }
            return false
        }
        expect(conflict, "a newer version goes to the merge")
        expect(title(drive.files[fileA]?.content) == "Elsewhere", "never written over unseen")
        expect(sink.saved.isEmpty, "not reported saved")
    }

    @MainActor
    static func testSaveFindsAnotherDevicesFile() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        // Another device made the note's file; this Mac has no tag yet.
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "Theirs"))
        sink.ignoresFetches = true
        sink.notes[a] = record(a, title: "Mine")
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files.values.filter { $0.name == NoteSyncDriveLayout.noteFileName(a) }.count == 1, "never a second file for the same note")
        expect(sink.failures.contains { if case .serverChanged(a, let payload, _) = $0 { return title(payload) == "Theirs" }; return false }, "their file goes to the merge")
    }

    /// What an unfinished Turn Off and Delete left goes, notes too (the
    /// format file went first); a file Quill didn't name stays.
    static func testDeleteLeftoversDeletesNotesAndRecordings() async {
        let drive = FakeDrive()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(UUID()), content: Data("{}".utf8))
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 1)
        _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: Data([1, 2, 3]))
        let other = drive.put("other.txt", content: Data())
        let client = DriveClient(transport: drive, tokens: FakeTokens(drive: drive))
        let result = await client.deleteLeftovers()
        precondition(result == .deleted, "\(result)")
        precondition(Array(drive.files.keys) == [other], "\(drive.files)")
    }

    /// Another device turned sync on there: nothing is deleted.
    static func testDeleteLeftoversLeavesAFolderInUse() async {
        let drive = FakeDrive()
        _ = drive.put(NoteSyncDriveLayout.formatFileName, content: NoteSyncDriveLayout.formatFileContent())
        _ = drive.put(NoteSyncDriveLayout.noteFileName(UUID()), content: Data("{}".utf8))
        let client = DriveClient(transport: drive, tokens: FakeTokens(drive: drive))
        let result = await client.deleteLeftovers()
        precondition(result == .inUse, "\(result)")
        precondition(drive.files.count == 2)
    }

    /// Another device turns sync on there while the recordings go: its
    /// notes stay.
    static func testDeleteLeftoversKeepsNotesOfAFolderTurnedOnMeanwhile() async {
        let drive = FakeDrive()
        let note = drive.put(NoteSyncDriveLayout.noteFileName(UUID()), content: Data("{}".utf8))
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 1)
        _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: Data([1, 2, 3]))
        var turnedOn = false
        drive.beforeDelete = {
            guard !turnedOn else { return }
            turnedOn = true
            _ = drive.put(NoteSyncDriveLayout.formatFileName, content: NoteSyncDriveLayout.formatFileContent())
        }
        let client = DriveClient(transport: drive, tokens: FakeTokens(drive: drive))
        let result = await client.deleteLeftovers()
        precondition(result == .inUse, "\(result)")
        precondition(drive.files[note] != nil, "the note another device now reads stays")
    }

    /// Another device turns sync on while the notes go: the notes not yet
    /// deleted stay.
    static func testDeleteLeftoversStopsAtTheNoteAfterTheFolderIsTurnedOn() async {
        let drive = FakeDrive()
        let notes = (0..<3).map { _ in drive.put(NoteSyncDriveLayout.noteFileName(UUID()), content: Data("{}".utf8)) }
        var deletes = 0
        drive.beforeDelete = {
            deletes += 1
            guard deletes == 1 else { return }
            _ = drive.put(NoteSyncDriveLayout.formatFileName, content: NoteSyncDriveLayout.formatFileContent())
        }
        let client = DriveClient(transport: drive, tokens: FakeTokens(drive: drive))
        let result = await client.deleteLeftovers()
        precondition(result == .inUse, "\(result)")
        precondition(deletes == 1, "no note is deleted after the format file is there")
        precondition(notes.filter { drive.files[$0] != nil }.count == 2, "\(drive.files)")
    }

    static func testDeleteLeftoversThatCantReachDriveFails() async {
        let drive = FakeDrive()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(UUID()), content: Data("{}".utf8))
        drive.offline = true
        let client = DriveClient(transport: drive, tokens: FakeTokens(drive: drive))
        let result = await client.deleteLeftovers()
        precondition(result == .failed, "\(result)")
        precondition(drive.files.count == 1)
    }

    @MainActor
    static func testDeleteRemovesTheFile() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        await engine.run()
        engine.enqueueDeletes([a])
        await engine.run()
        expect(drive.files[fileA] == nil, "file deleted")
        expect(sink.deleted == [a], "delete reported")
        // A delete of a file gone already is done too.
        let b = UUID()
        engine.enqueueDeletes([b])
        await engine.run()
        expect(sink.deleted == [a, b], "deleting a missing note is done")
        expect(engine.currentState.pendingDeletes.isEmpty, "delete queue empty")
    }

    @MainActor
    static func testOfflineKeepsChanges() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "A")
        drive.offline = true
        engine.enqueueSaves([a])
        let ok = await engine.run()
        expect(!ok && sink.offline, "offline run reports offline")
        expect(engine.currentState.pendingSaves == [a], "save kept while offline")
        drive.offline = false
        await engine.run()
        expect(engine.currentState.pendingSaves.isEmpty && sink.saved == [a], "sent once online")
    }

    @MainActor
    static func testStorageFullAndAccount() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "A")
        drive.storageFull = true
        engine.enqueueSaves([a])
        await engine.run()
        expect(sink.failures.contains { if case .quotaExceeded(a) = $0 { return true }; return false }, "full Drive reads as quota")
        drive.storageFull = false
        sink.failures = []
        drive.refuseTokens = true
        engine.enqueueSaves([a])
        await engine.run()
        expect(engine.currentState.pendingSaves == [a], "kept while the account needs attention")
        drive.refuseTokens = false
    }

    @MainActor
    static func testExpiredTokenRefreshesOnce() async {
        let drive = FakeDrive()
        drive.expiredTokens = ["Bearer stale"]
        let (engine, _) = make(drive)
        let ok = await engine.run()
        expect(ok, "a refused token is refreshed and the run goes on")
    }

    @MainActor
    static func testRefusedPageTokenListsAgain() async {
        let drive = FakeDrive()
        let a = UUID()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let url = stateURL()
        var state = NoteSyncDriveEngineState()
        state.pageToken = "999"
        state.formatChecked = false
        try! JSONEncoder().encode(state).write(to: url)
        let (engine, sink) = make(drive, url: url)
        let ok = await engine.run()
        expect(ok && sink.fetched.map(\.noteID) == [a], "a refused token lists the folder again")
        expect(engine.currentState.pageToken != "999", "a new token saved")
    }

    @MainActor
    static func testDuplicatesFoldIntoSmallestID() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        let (engine, sink) = make(drive)
        await engine.run()
        expect(sink.fetched.count == 2, "both copies go to the merge")
        expect(sink.fetched.allSatisfy { NoteSyncDriveFileTag.decode($0.systemFields)?.fileID == "f001" }, "both tagged with the kept file")
        expect(drive.files["f002"] != nil, "the copy stays until the merge is saved")
        // The coordinator merges the kept file's copy and sends again.
        guard case .serverChanged(a, _, let fields)? = sink.failures.first(where: { if case .serverChanged = $0 { return true }; return false }) else {
            expect(false, "the save reads the kept file first")
            return
        }
        sink.tags[a] = fields
        sink.failures = []
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files["f001"] != nil && drive.files["f002"] == nil, "the larger ID is removed once the merge is saved")
        expect(engine.currentState.extraCopies.isEmpty, "nothing left to remove")
    }

    @MainActor
    static func testEditDuringSendIsSent() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "First")
        engine.enqueueSaves([a])
        await engine.run()
        // This fake overwrites a note with what it fetches; the coordinator
        // merges by clocks instead. Keep the local edits as they are.
        sink.ignoresFetches = true
        sink.notes[a] = record(a, title: "Second")
        drive.beforeUpdate = {
            // The person edits again while the update is in flight.
            DispatchQueue.main.sync {
                sink.notes[a] = record(a, title: "Third")
                engine.enqueueSaves([a])
            }
        }
        engine.enqueueSaves([a])
        await engine.run()
        await engine.run()
        let file = drive.files.values.first { $0.name == NoteSyncDriveLayout.noteFileName(a) }
        expect(title(file?.content) == "Third", "an edit made while sending goes up too")
        expect(engine.currentState.pendingSaves.isEmpty, "then the queue is empty")
    }

    @MainActor
    static func testOnlineAgainClearsOffline() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        drive.offline = true
        await engine.run()
        expect(sink.offline, "offline reported")
        drive.offline = false
        await engine.run()
        expect(!sink.offline, "online reported once a run gets through")
    }

    @MainActor
    static func testConcurrentRunsAllReturn() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<20 { group.addTask { await engine.run() } }
            var count = 0
            for await _ in group { count += 1 }
            expect(count == 20, "every caller returns")
        }
    }

    @MainActor
    static func testRemovalsWhileEmptiedElsewhereKeepNotes() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        await engine.run()
        // Another device's Turn Off and Delete: format first, then notes.
        for (id, file) in drive.files where file.name == NoteSyncDriveLayout.formatFileName { drive.remove(id) }
        drive.remove(fileA)
        await engine.run()
        expect(sink.zoneDeleted, "read as emptied elsewhere")
        expect(sink.deletions.isEmpty, "no note deleted here")
    }

    @MainActor
    static func testLostStateStillSeesDeletions() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let url = stateURL()
        let (engine, sink) = make(drive, url: url)
        await engine.run()
        engine.stop(forgetState: false)
        drive.remove(fileA)
        try! Data("broken".utf8).write(to: url)
        let (engine2, sink2) = make(drive, url: url)
        sink2.tags = sink.tags
        sink2.notes = sink.notes
        await engine2.run()
        expect(sink2.deletions == [a], "a note synced before is read as deleted elsewhere")
    }

    @MainActor
    static func testOldStateFileStillReads() async {
        let data = Data("{\"pageToken\":\"5\",\"pendingSaves\":[]}".utf8)
        let state = try? JSONDecoder().decode(NoteSyncDriveEngineState.self, from: data)
        expect(state?.pageToken == "5" && state?.noteFiles.isEmpty == true && state?.formatChecked == false, "missing keys take their defaults")
    }

    @MainActor
    static func testNewerFormatStops() async {
        let drive = FakeDrive()
        _ = drive.put(NoteSyncDriveLayout.formatFileName, content: Data("{\"format\":2}".utf8))
        let a = UUID()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        let ok = await engine.run()
        expect(!ok && sink.fetched.isEmpty, "a newer format is not read")
    }

    @MainActor
    static func testFolderEmptiedElsewhere() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        for (id, file) in drive.files where file.name == NoteSyncDriveLayout.formatFileName { drive.remove(id) }
        let ok = await engine.run()
        expect(!ok && sink.zoneDeleted, "a lost format file means deleted elsewhere")
        expect(!drive.files.values.contains { $0.name == NoteSyncDriveLayout.formatFileName }, "not written again")
    }

    @MainActor
    static func testStateSurvivesRelaunch() async {
        let drive = FakeDrive()
        let url = stateURL()
        let (engine, sink) = make(drive, url: url)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "A")
        drive.offline = true
        engine.enqueueSaves([a])
        await engine.run()
        engine.stop(forgetState: false)
        let restored = NoteSyncDriveEngine.loadState(from: url)
        expect(restored.pendingSaves == [a] && restored.pageToken != nil && restored.formatChecked, "queue and token saved")
        engine.stop(forgetState: true)
        expect(!FileManager.default.fileExists(atPath: url.path), "forgetting removes the state")
    }

    @MainActor
    static func testDeleteAll() async {
        let drive = FakeDrive()
        let a = UUID()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        _ = drive.put("audio-\(a.uuidString)-0123456789abcdef-0.part", content: Data("x".utf8))
        let (engine, _) = make(drive)
        await engine.run()
        let complete = try! await engine.deleteAllFromICloud()
        expect(complete, "every file deleted")
        expect(drive.files.isEmpty, "folder empty")
        let deletes = drive.requests.filter { $0.hasPrefix("DELETE") }
        expect(deletes.count == 3, "format, notes, then audio")
        _ = drive.put("photo.jpg", content: Data("x".utf8))
        _ = try? await engine.deleteAllFromICloud()
        expect(drive.files.values.contains { $0.name == "photo.jpg" }, "files Quill doesn't write stay")
    }

    @MainActor
    static func testDeleteAllWaitsForASend() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID()
        sink.notes[a] = record(a, title: "A")
        var deleting: Task<Bool, Error>?
        drive.beforeCreate = {
            // Turn Off and Delete is pressed while the note goes up.
            DispatchQueue.main.sync { deleting = Task { try await engine.deleteAllFromICloud() } }
            Thread.sleep(forTimeInterval: 0.2)
        }
        engine.enqueueSaves([a])
        await engine.run()
        let complete = try? await deleting?.value
        expect(complete == true, "the delete finishes")
        expect(drive.files.isEmpty, "the note sent meanwhile is deleted too")
    }

    @MainActor
    static func testDeleteAllFailureKeepsTheQueue() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let a = UUID(), b = UUID()
        sink.notes[a] = record(a, title: "A")
        drive.offline = true
        engine.enqueueSaves([a])
        engine.enqueueDeletes([b])
        await engine.run()
        let deleted = try? await engine.deleteAllFromICloud()
        expect(deleted == nil, "the delete fails offline")
        expect(engine.currentState.pendingSaves == [a] && engine.currentState.pendingDeletes == [b], "the queue is kept")
        drive.offline = false
        await engine.run()
        expect(sink.saved == [a], "and sent once online")
    }

    @MainActor
    static func testChangedFormatFileIsReadAgain() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let formatID = drive.files.first { $0.value.name == NoteSyncDriveLayout.formatFileName }!.key
        drive.change(formatID, content: Data("{\"format\":2}".utf8))
        let a = UUID()
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let ok = await engine.run()
        expect(!ok && sink.fetched.isEmpty, "a format changed to a newer one stops the run")
    }

    @MainActor
    static func testLostStateWithTagsDoesNotWriteAFormat() async {
        let drive = FakeDrive()
        let a = UUID()
        let (engine, sink) = make(drive)
        sink.notes[a] = record(a, title: "A")
        sink.tags[a] = NoteSyncDriveFileTag(fileID: "f050", version: 3).encoded()
        let ok = await engine.run()
        expect(!ok && sink.zoneDeleted, "read as emptied elsewhere")
        expect(sink.deletions.isEmpty && sink.notes[a] != nil, "the note stays")
        expect(drive.files.isEmpty, "no format file written")
    }

    @MainActor
    static func testUnmergedCopyStays() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        let (engine, sink) = make(drive)
        sink.skips = [a]
        await engine.run()
        expect(engine.currentState.extraCopies.isEmpty, "a copy not merged isn't marked to remove")
        sink.skips = []
        sink.notes[a] = record(a, title: "Here")
        sink.tags[a] = NoteSyncDriveFileTag(fileID: "f001", version: 1).encoded()
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files["f002"] != nil, "and it stays in Drive")
    }

    @MainActor
    static func testCopyThatBecameTheOnlyOneStays() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        let (engine, sink) = make(drive)
        await engine.run()
        expect(engine.currentState.extraCopies[a] == ["f002"], "the second copy is marked")
        // The kept copy goes before the merge is saved.
        drive.remove("f001")
        await engine.run()
        expect(engine.currentState.extraCopies[a] == nil, "the only copy left isn't marked")
        sink.notes[a] = record(a, title: "Here")
        sink.tags[a] = NoteSyncDriveFileTag(fileID: "f002", version: drive.files["f002"]?.version).encoded()
        sink.failures = []
        engine.enqueueSaves([a])
        await engine.run()
        expect(title(drive.files["f002"]?.content) == "Here", "the save goes to it and it stays")
    }

    @MainActor
    static func testReplacedInOnePageKeepsTheNote() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        let (engine, sink) = make(drive)
        await engine.run()
        drive.remove("f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        await engine.run()
        expect(sink.deletions.isEmpty, "a note whose file was replaced isn't deleted")
        expect(sink.notes[a].flatMap { try? NoteSyncPayload.encode($0) }.flatMap(title) == "Two", "it holds the new file")
    }

    @MainActor
    static func testFindReadsEveryPage() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        await engine.run()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        for id in ["f001", "f002", "f003"] { _ = drive.put(name, content: payload(a, title: id), id: id) }
        drive.pageLimit = 1
        let copies = try? await engine.noteCopiesInICloud([a])
        guard case .found(let fetched)? = copies?[a] else {
            expect(false, "a copy is found")
            return
        }
        expect(NoteSyncDriveFileTag.decode(fetched.systemFields)?.fileID == "f001", "the smallest ID across pages")
        engine.stop(forgetState: false)
        let (engine2, _) = make(drive)
        engine2.enqueueDeletes([a])
        await engine2.run()
        expect(!drive.files.values.contains { $0.name == name }, "a delete removes the copies on every page")
    }

    /// A note deleted here whose delete is still queued, with second copies
    /// in Drive: the merge of the copies doesn't drop the delete, and every
    /// copy goes (#1026).
    @MainActor
    static func testAQueuedDeleteOutlastsAMergeOfCopies() async {
        let drive = FakeDrive()
        let (first, _) = make(drive)
        await first.run()
        first.stop(forgetState: false)
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        for id in ["f001", "f002", "f003"] { _ = drive.put(name, content: payload(a, title: id), id: id) }
        let (engine, _) = make(drive)
        engine.enqueueDeletes([a])
        await engine.run()
        expect(!drive.files.values.contains { $0.name == name }, "every copy of the deleted note goes")
    }

    /// The note comes back while its delete waited behind a merge: it is
    /// saved again, so the merge reaches its kept file and the copies go.
    @MainActor
    static func testANoteBackAfterAMergeWaitedIsSaved() async {
        let drive = FakeDrive()
        drive.offline = true
        let a = UUID(), b = UUID()
        var waiting = NoteSyncDriveEngineState()
        waiting.pendingDeletes = [a, b]
        waiting.extraCopies = [a: ["f002", "f003"]]
        let url = stateURL()
        try? JSONEncoder().encode(waiting).write(to: url)
        let (engine, _) = make(drive, url: url)
        engine.cancelDeletes([a, b])
        expect(engine.currentState.pendingDeletes.isEmpty, "the deletes are off")
        expect(engine.currentState.pendingSaves == [a], "the note whose copies were merged is saved; the other isn't")
        engine.stop(forgetState: false)
    }

    @MainActor
    static func testDeleteAllStoppedAfterTheFormatWaits() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        await engine.run()
        // Offline right after the format file is deleted.
        var deletes = 0
        drive.beforeDelete = {
            deletes += 1
            if deletes == 2 { drive.offline = true }
        }
        var failed: Error?
        do { _ = try await engine.deleteAllFromICloud() } catch { failed = error }
        expect(failed as? NoteSyncDriveError == .deleteIncomplete, "a note left throws")
        expect(drive.files[fileA] != nil, "the note file is still there")
        drive.offline = false
        drive.beforeDelete = nil
        let ok = await engine.run()
        expect(!ok && !sink.zoneDeleted, "runs wait instead of reading it as deleted elsewhere")
        let complete = try? await engine.deleteAllFromICloud()
        expect(complete == true && drive.files.isEmpty, "the delete done again finishes")
        expect(!engine.currentState.deleteAllIncomplete, "and runs go again")
    }

    @MainActor
    static func testNotTakenFetchComesAgain() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        let (engine, sink) = make(drive)
        sink.refuses = true
        let ok = await engine.run()
        expect(!ok && engine.currentState.pageToken == nil, "the position isn't saved")
        sink.refuses = false
        await engine.run()
        expect(engine.currentState.extraCopies[a] == ["f002"], "the copy is marked once taken")
    }

    @MainActor
    static func testNotTakenDeletionComesAgain() async {
        let drive = FakeDrive()
        let a = UUID()
        let fileA = drive.put(NoteSyncDriveLayout.noteFileName(a), content: payload(a, title: "A"))
        let (engine, sink) = make(drive)
        await engine.run()
        drive.remove(fileA)
        sink.refuses = true
        await engine.run()
        expect(sink.deletions.isEmpty, "not taken")
        sink.refuses = false
        await engine.run()
        expect(sink.deletions == [a], "the deletion comes again")
    }

    @MainActor
    static func testSkippedCopyLosesItsApproval() async {
        let drive = FakeDrive()
        let a = UUID()
        let name = NoteSyncDriveLayout.noteFileName(a)
        _ = drive.put(name, content: payload(a, title: "One"), id: "f001")
        _ = drive.put(name, content: payload(a, title: "Two"), id: "f002")
        let (engine, sink) = make(drive)
        await engine.run()
        expect(engine.currentState.extraCopies[a] == ["f002"], "merge approved")
        // Another device writes what this version can't read into the copy.
        drive.change("f002", content: Data("newer".utf8))
        sink.skips = [a]
        await engine.run()
        expect(engine.currentState.extraCopies[a] == nil, "the approval goes")
        // The copy stays unreadable to this version, as the coordinator
        // keeps skipping it.
        sink.tags[a] = NoteSyncDriveFileTag(fileID: "f001", version: drive.files["f001"]?.version).encoded()
        sink.notes[a] = record(a, title: "Here")
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files["f002"] != nil, "the copy it couldn't read stays")
    }

    /// A recording of `bytes` bytes, each byte its offset's low bits.
    static func recording(_ bytes: Int) -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("quill-drive-audio-\(UUID().uuidString).wav")
        try! Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: url)
        return url
    }

    @MainActor
    static func addAudio(_ sink: FakeSink, bytes: Int, index: Int = 0) -> (NoteAudioPartID, URL) {
        let url = recording(bytes)
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: index)
        sink.audio[part] = NoteSyncOutgoingAudio(part: part, fileURL: url, byteCount: Int64(bytes))
        return (part, url)
    }

    @MainActor
    static func testAudioPartUploadsInChunks() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let size = 5 * 1024 * 1024 + 123
        let (part, url) = addAudio(sink, bytes: size)
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        let file = drive.files.values.first { $0.name == NoteSyncDriveLayout.audioFileName(part) }
        expect(file?.content == (try? Data(contentsOf: url)), "the part's bytes go up whole")
        expect(file?.properties["kind"] == "audio" && file?.properties["index"] == "0" && file?.properties["count"] == "1", "part properties")
        expect(drive.requests.filter { $0 == "PUT chunk" }.count == 3, "in 2 MiB chunks")
        expect(sink.savedParts == [part], "saved reported")
        expect(engine.currentState.pendingAudioSaves.isEmpty, "queue emptied")
    }

    /// A stale part leaves the queue before sync hears of it, so its count
    /// is right then and not only after the next pass (#1032).
    @MainActor
    static func testADroppedStalePartIsTold() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        var waiting: [Int] = []
        sink.onWentThrough = { waiting.append(engine.pendingAudioSaves().count) }
        engine.enqueueAudioSaves([NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 0)])
        await engine.run()
        await engine.audioSent()
        expect(waiting == [0] && sink.savedParts.isEmpty, "told once, after it left: \(waiting)")
    }

    @MainActor
    static func testCutOffUploadIsSentAgain() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let (part, url) = addAudio(sink, bytes: 5 * 1024 * 1024)
        drive.offlineAfterChunks = 1
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        expect(engine.currentState.pendingAudioSaves == [part.recordName], "kept when cut off")
        expect(sink.audioFailures.contains { if case .network = $0 { return true }; return false }, "read as offline")
        expect(!drive.files.values.contains { $0.name == NoteSyncDriveLayout.audioFileName(part) }, "no file from half an upload")
        drive.offlineAfterChunks = nil
        await engine.run()
        await engine.audioSent()
        let copies = drive.files.values.filter { $0.name == NoteSyncDriveLayout.audioFileName(part) }
        expect(copies.count == 1 && copies.first?.content == (try? Data(contentsOf: url)), "sent again, once")
    }

    @MainActor
    static func testPartAlreadyThereIsNotSentAgain() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let (part, _) = addAudio(sink, bytes: 1000)
        _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: Data("there".utf8))
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        expect(!drive.requests.contains("PUT chunk"), "nothing uploaded")
        expect(sink.savedParts == [part], "but reported saved")
    }

    @MainActor
    static func testOnePartAPass() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let (first, _) = addAudio(sink, bytes: 1000)
        let (second, _) = addAudio(sink, bytes: 1000)
        engine.enqueueAudioSaves([first, second])
        await engine.run()
        await engine.audioSent()
        expect(Set(sink.savedParts) == [first, second], "every part goes up, one a pass")
        expect(engine.currentState.pendingAudioSaves.isEmpty, "queue emptied")
    }

    @MainActor
    static func testAudioDelete() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 1)
        let id = drive.put(NoteSyncDriveLayout.audioFileName(part), content: Data("x".utf8))
        engine.enqueueAudioDeletes([part])
        await engine.run()
        expect(drive.files[id] == nil && sink.deletedParts == [part], "the part is deleted")
        engine.enqueueAudioDeletes([part])
        await engine.run()
        expect(sink.deletedParts == [part, part] && engine.currentState.pendingAudioDeletes.isEmpty, "deleting a missing part is done")
    }

    @MainActor
    static func testLookUp() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        let note = UUID()
        let parts = (0..<30).map { NoteAudioPartID(noteID: note, key: "0123456789abcdef", index: $0) }
        for part in parts where part.index % 2 == 0 { _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: Data()) }
        let few = try? await engine.lookUpAudioParts(Array(parts.prefix(4)))
        expect(few?.found == [parts[0], parts[2]] && few?.unread.isEmpty == true, "a few parts, by name")
        let many = try? await engine.lookUpAudioParts(parts)
        expect(many?.found == Set(parts.filter { $0.index % 2 == 0 }), "many parts, by listing")
        drive.offline = true
        let offline = try? await engine.lookUpAudioParts(Array(parts.prefix(2)))
        expect(offline == nil, "offline throws")
        drive.offline = false
    }

    @MainActor
    static func testAllAudioPartsAndTimes() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        let a = UUID(), b = UUID()
        let partA = NoteAudioPartID(noteID: a, key: "0123456789abcdef", index: 0)
        let partB = NoteAudioPartID(noteID: b, key: "0123456789abcdef", index: 0)
        _ = drive.put(NoteSyncDriveLayout.audioFileName(partA), content: Data())
        _ = drive.put(NoteSyncDriveLayout.audioFileName(partB), content: Data())
        _ = drive.put(NoteSyncDriveLayout.noteFileName(a), content: Data())
        let all = try? await engine.allAudioParts()
        expect(Set(all?.map(\.part) ?? []) == [partA, partB], "only parts")
        expect(all?.first?.saved == ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"), "saved when Drive says")
        let ofA = try? await engine.audioParts(ofNotes: [a])
        expect(ofA == [partA], "one note's parts")
    }

    @MainActor
    static func testFetchAudioPart() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 0)
        let content = try! Data(contentsOf: recording(9 * 1024 * 1024 + 7))
        _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: content)
        let seen = ProgressLog()
        let url = try? await engine.fetchAudioPart(part) { seen.add($0) }
        expect(url.flatMap { try? Data(contentsOf: $0) } == content, "downloaded whole")
        expect(seen.values.count == 3 && seen.values.last == 1, "progress a piece at a time")
        if let url { try? FileManager.default.removeItem(at: url) }
        let other = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 0)
        do {
            _ = try await engine.fetchAudioPart(other) { _ in }
            expect(false, "a missing part fails")
        } catch {
            expect(error as? NoteAudioPartFetchError == .missing, "a missing part reads as missing")
        }
        drive.offline = true
        do {
            _ = try await engine.fetchAudioPart(part) { _ in }
        } catch {
            expect(error as? NoteAudioPartFetchError == .offline, "offline reads as offline")
        }
        drive.offline = false
    }
}

extension NoteSyncDriveEngineTests {
    @MainActor
    static func testTextGoesWhileAPartUploads() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let (part, _) = addAudio(sink, bytes: 3 * 1024 * 1024)
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        var held = false
        drive.beforeChunk = {
            guard !held else { return }
            held = true
            started.signal()
            release.wait()
        }
        engine.enqueueAudioSaves([part])
        await engine.run()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                started.wait()
                done.resume()
            }
        }
        let a = UUID()
        sink.notes[a] = record(a, title: "Typed while uploading")
        engine.enqueueSaves([a])
        await engine.run()
        expect(drive.files.values.contains { $0.name == NoteSyncDriveLayout.noteFileName(a) }, "the note goes up during the upload")
        release.signal()
        await engine.audioSent()
        expect(sink.savedParts == [part], "and the part after")
    }

    @MainActor
    static func testWholeFileAfterAPiece() async {
        let drive = FakeDrive()
        let (engine, _) = make(drive)
        let part = NoteAudioPartID(noteID: UUID(), key: "0123456789abcdef", index: 0)
        let content = try! Data(contentsOf: recording(6 * 1024 * 1024))
        _ = drive.put(NoteSyncDriveLayout.audioFileName(part), content: content)
        drive.wholeFileAfterFirstPiece = true
        let url = try? await engine.fetchAudioPart(part) { _ in }
        expect(url.flatMap { try? Data(contentsOf: $0) } == content, "a whole-file reply replaces the pieces")
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    @MainActor
    static func testOwnUploadFoundBeforeSearchSeesIt() async {
        let drive = FakeDrive()
        let (engine, sink) = make(drive)
        await engine.run()
        let (part, _) = addAudio(sink, bytes: 1000)
        drive.hiddenFromSearch = [NoteSyncDriveLayout.audioFileName(part)]
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        let lookup = try? await engine.lookUpAudioParts([part])
        expect(lookup?.found == [part], "found by its ID")
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        expect(drive.files.values.filter { $0.name == NoteSyncDriveLayout.audioFileName(part) }.count == 1, "never uploaded twice")
        let many = (1...25).map { NoteAudioPartID(noteID: part.noteID, key: part.key, index: $0) } + [part]
        let listed = try? await engine.lookUpAudioParts(many)
        expect(listed?.found == [part], "found by ID beside a listing too")
    }

    @MainActor
    static func testStopMidUploadKeepsThePart() async {
        let drive = FakeDrive()
        let url = stateURL()
        let (engine, sink) = make(drive, url: url)
        await engine.run()
        let (part, _) = addAudio(sink, bytes: 5 * 1024 * 1024)
        var stopped = false
        drive.beforeChunk = {
            guard !stopped else { return }
            stopped = true
            engine.stop(forgetState: false)
        }
        engine.enqueueAudioSaves([part])
        await engine.run()
        await engine.audioSent()
        expect(!sink.audioFailures.contains { if case .failed = $0 { return true }; return false }, "a stop isn't a failure")
        expect(NoteSyncDriveEngine.loadState(from: url).pendingAudioSaves == [part.recordName], "the part stays queued")
    }
}

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [Double] = []
    var values: [Double] { lock.withLock { log } }
    func add(_ value: Double) { lock.withLock { log.append(value) } }
}
