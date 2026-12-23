import Foundation

/// Sends a Drive request: the app's `URLSession`, or a fake Drive in tests.
public protocol NoteSyncDriveTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Sends Drive requests with the shared session.
public struct NoteSyncDriveURLSession: NoteSyncDriveTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// Gives the signed-in Google account's access token for `drive.appdata`.
/// `forceRefresh` asks for a new one after Drive refused the last.
public protocol NoteSyncDriveTokenProvider: Sendable {
    func accessToken(forceRefresh: Bool) async throws -> String
}

/// A failed Drive request, as the engine reads it.
public enum NoteSyncDriveError: Error, Equatable, Sendable {
    case drive(NoteSyncDriveAPI.Failure)
    /// No connection, or the request timed out.
    case offline
    /// No Google account to ask with (signed out, or the token was revoked).
    case signedOut
    /// The folder holds a format newer than this version reads.
    case newerFormat(Int)
    /// A reply that isn't what Drive sends.
    case unreadable
    /// The folder was emptied by Turn Off and Delete on another device.
    case emptiedElsewhere
    /// This device's Turn Off and Delete stopped after the format file went:
    /// note files are left, and no run reads or writes until it is done.
    case deleteIncomplete
    /// The coordinator didn't take what was fetched (sync stopped, or the
    /// store wasn't ready): the position isn't saved, so it comes again.
    case notApplied
}

/// One run's Drive requests: the token added, refreshed once when Drive
/// refuses it, and each reply read into a value or a `NoteSyncDriveError`.
public struct DriveClient: Sendable {
    public let transport: NoteSyncDriveTransport
    public let tokens: NoteSyncDriveTokenProvider

    public init(transport: NoteSyncDriveTransport, tokens: NoteSyncDriveTokenProvider) {
        self.transport = transport
        self.tokens = tokens
    }

    public func call(_ request: URLRequest) async throws -> Data {
        try await exchange(request).0
    }

    /// The reply itself, for a header or a status that isn't a failure
    /// (`accepting`, such as a resumable upload's 308).
    public func exchange(_ request: URLRequest, accepting: Set<Int> = []) async throws -> (Data, HTTPURLResponse) {
        var refreshed = false
        while true {
            let token: String
            do {
                token = try await tokens.accessToken(forceRefresh: refreshed)
            } catch let error as NoteSyncDriveError {
                throw error
            } catch let error as URLError where Self.isOffline(error) {
                throw NoteSyncDriveError.offline
            } catch {
                throw NoteSyncDriveError.signedOut
            }
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await transport.send(NoteSyncDriveAPI.authorized(request, accessToken: token))
            } catch let error as URLError where Self.isOffline(error) {
                throw NoteSyncDriveError.offline
            }
            if accepting.contains(response.statusCode) { return (data, response) }
            switch NoteSyncDriveAPI.failure(status: response.statusCode, body: data) {
            case nil:
                return (data, response)
            case .tokenExpired? where !refreshed:
                refreshed = true
            case let failure?:
                throw NoteSyncDriveError.drive(failure)
            }
        }
    }

    public static func isOffline(_ error: URLError) -> Bool {
        [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            .contains(error.code)
    }

    private func decode<T>(_ data: Data, _ read: (Data) throws -> T) throws -> T {
        do { return try read(data) } catch { throw NoteSyncDriveError.unreadable }
    }

    public func startPageToken() async throws -> String {
        try decode(try await call(NoteSyncDriveAPI.startPageTokenRequest()), NoteSyncDriveAPI.decodeStartPageToken)
    }

    public func changes(pageToken: String) async throws -> NoteSyncDriveAPI.ChangeList {
        try decode(try await call(NoteSyncDriveAPI.changesRequest(pageToken: pageToken)), NoteSyncDriveAPI.decodeChangeList)
    }

    public func listAll() async throws -> [NoteSyncDriveLayout.File] {
        var files: [NoteSyncDriveLayout.File] = []
        var pageToken: String?
        repeat {
            let page = try decode(try await call(NoteSyncDriveAPI.listRequest(pageToken: pageToken)), NoteSyncDriveAPI.decodeFileList)
            files += page.files
            pageToken = page.nextPageToken
        } while pageToken != nil
        return files
    }

    public func find(name: String) async throws -> [NoteSyncDriveLayout.File] {
        var files: [NoteSyncDriveLayout.File] = []
        var pageToken: String?
        repeat {
            let page = try decode(try await call(NoteSyncDriveAPI.findRequest(name: name, pageToken: pageToken)), NoteSyncDriveAPI.decodeFileList)
            files += page.files
            pageToken = page.nextPageToken
        } while pageToken != nil
        return files
    }

    public func metadata(fileID: String) async throws -> NoteSyncDriveLayout.File {
        try decode(try await call(NoteSyncDriveAPI.metadataRequest(fileID: fileID)), NoteSyncDriveAPI.decodeFile)
    }

    public func download(fileID: String) async throws -> Data {
        try await call(NoteSyncDriveAPI.downloadRequest(fileID: fileID))
    }

    public func create(name: String, appProperties: [String: String], content: Data, contentType: String) async throws -> NoteSyncDriveLayout.File {
        let request = try NoteSyncDriveAPI.createRequest(name: name, appProperties: appProperties, content: content, contentType: contentType)
        return try decode(try await call(request), NoteSyncDriveAPI.decodeFile)
    }

    public func update(fileID: String, appProperties: [String: String], content: Data, contentType: String) async throws -> NoteSyncDriveLayout.File {
        let request = try NoteSyncDriveAPI.updateRequest(fileID: fileID, appProperties: appProperties, content: content, contentType: contentType)
        return try decode(try await call(request), NoteSyncDriveAPI.decodeFile)
    }

    public func delete(fileID: String) async throws {
        _ = try await call(NoteSyncDriveAPI.deleteRequest(fileID: fileID))
    }

    /// Sends `range` of `file` as a new Drive file, a chunk at a time,
    /// through one resumable session.
    public func upload(name: String, appProperties: [String: String], file: URL, range: Range<Int64>) async throws -> NoteSyncDriveLayout.File {
        let total = Int64(range.count)
        let start = try NoteSyncDriveAPI.resumableCreateRequest(
            name: name,
            appProperties: appProperties,
            contentType: "application/octet-stream",
            byteCount: total
        )
        let (_, response) = try await exchange(start)
        guard let session = NoteSyncDriveAPI.resumableSessionURL(from: response) else { throw NoteSyncDriveError.unreadable }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        var offset: Int64 = 0
        while true {
            try Task.checkCancellation()
            let length = min(Int64(NoteSyncDriveAPI.chunkSize), total - offset)
            try input.seek(toOffset: UInt64(range.lowerBound + offset))
            let body = try input.read(upToCount: Int(length)) ?? Data()
            guard body.count == Int(length) else { throw NoteAudioPartsError.pastEnd }
            var request = NoteSyncDriveAPI.chunkRequest(sessionURL: session, offset: offset, length: length, total: total)
            request.httpBody = body
            let (data, reply) = try await exchange(request, accepting: [308])
            switch NoteSyncDriveAPI.chunkReply(status: reply.statusCode, range: reply.value(forHTTPHeaderField: "Range"), body: data) {
            case .finished(let saved)?:
                return saved
            case .next(let next)?:
                // Drive kept less than sent: the rest goes from where it is.
                guard next > offset || length == 0, next < total else { throw NoteSyncDriveError.unreadable }
                offset = next
            case nil:
                throw NoteSyncDriveError.unreadable
            }
        }
    }
}

/// What became of what a Turn Off and Delete left behind.
public enum NoteSyncLeftoverAudio: Equatable, Sendable {
    case deleted
    /// Not this device's to delete any more: the place holds notes again
    /// (another device turned sync on there and uses it).
    case inUse
    /// The place couldn't be reached, or something couldn't be deleted.
    case failed
}

extension DriveClient {
    /// Deletes again what an unfinished Turn Off and Delete left in Drive,
    /// while sync is off: recordings, then notes, since the format file
    /// went first and a device turning sync on would read them back. Left
    /// alone once the folder holds a format file again: another device
    /// turned sync on there and uses it. The folder is listed again before
    /// the notes, and the format file looked for again before each note,
    /// so one turned on meanwhile keeps them (all but the one being
    /// deleted then: Drive has no delete that checks first). Every file is
    /// tried even after one fails; one already gone counts as deleted. A
    /// note left counts as a failure too, so it is tried again before sync
    /// turns on.
    public func deleteLeftovers() async -> NoteSyncLeftoverAudio {
        var failed = false
        for kind in [LeftoverKind.audio, .note] {
            switch await leftovers(kind) {
            case .unreachable: return .failed
            case .inUse: return .inUse
            case .files(let files):
                switch await deleteAll(files, checkingFormat: kind == .note) {
                case .deleted: break
                case .failed: failed = true
                case .inUse: return .inUse
                }
            }
        }
        return failed ? .failed : .deleted
    }

    private enum LeftoverKind { case audio, note }

    private enum Leftovers {
        case unreachable
        /// A format file is there.
        case inUse
        case files([NoteSyncDriveLayout.File])
    }

    /// The folder listed now: its files of one kind.
    private func leftovers(_ kind: LeftoverKind) async -> Leftovers {
        guard let files = try? await listAll() else { return .unreachable }
        let items = files.map { (file: $0, item: NoteSyncDriveLayout.item(of: $0)) }
        if items.contains(where: { $0.item == .format }) { return .inUse }
        return .files(items.compactMap { entry in
            switch (entry.item, kind) {
            case (.audio?, .audio), (.note?, .note): entry.file
            default: nil
            }
        })
    }

    /// Deletes the files; with `checkingFormat`, stops with `.inUse` once
    /// the format file is there before the next one, and with `.failed`
    /// when it can't be looked for.
    private func deleteAll(_ files: [NoteSyncDriveLayout.File], checkingFormat: Bool) async -> NoteSyncLeftoverAudio {
        var failed = false
        for file in files {
            if checkingFormat {
                guard let formats = try? await find(name: NoteSyncDriveLayout.formatFileName) else { return .failed }
                if !formats.isEmpty { return .inUse }
            }
            do {
                try await delete(fileID: file.id)
            } catch NoteSyncDriveError.drive(.notFound) {
            } catch {
                failed = true
            }
        }
        return failed ? .failed : .deleted
    }
}
