import Foundation

/// The Google Drive v3 requests Quill's sync makes, and how their replies
/// read (woosublee/quill#1007). Every request stays in `appDataFolder`.
/// Each app sends them with its own transport and access token; nothing
/// here talks to the network.
public enum NoteSyncDriveAPI {
    public static let scope = "https://www.googleapis.com/auth/drive.appdata"

    static let base = URL(string: "https://www.googleapis.com/drive/v3")!
    static let uploadBase = URL(string: "https://www.googleapis.com/upload/drive/v3")!
    /// What a listing returns for each file: enough to tell what it is.
    static let fileFields = "id,name,appProperties,version,modifiedTime"
    /// The most files Drive returns in one page of a listing or changes.
    public static let pageSize = 1000

    // MARK: Requests

    public static func startPageTokenRequest() -> URLRequest {
        request(base, path: "changes/startPageToken", query: [])
    }

    public static func changesRequest(pageToken: String) -> URLRequest {
        request(base, path: "changes", query: [
            URLQueryItem(name: "pageToken", value: pageToken),
            URLQueryItem(name: "spaces", value: NoteSyncDriveLayout.space),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "includeRemoved", value: "true"),
            URLQueryItem(name: "fields", value: "nextPageToken,newStartPageToken,changes(fileId,removed,file(\(fileFields),trashed))"),
        ])
    }

    /// Lists every file in the folder, a page at a time.
    public static func listRequest(pageToken: String?) -> URLRequest {
        var query = [
            URLQueryItem(name: "spaces", value: NoteSyncDriveLayout.space),
            // As the changes feed reads a trashed file as removed.
            URLQueryItem(name: "q", value: "trashed = false"),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "fields", value: "nextPageToken,files(\(fileFields))"),
        ]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return request(base, path: "files", query: query)
    }

    /// Lists only the files of one name, to find a note before writing it.
    /// Read every page, as for `listRequest`: copies left over must all be seen.
    public static func findRequest(name: String, pageToken: String? = nil) -> URLRequest {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        var query = [
            URLQueryItem(name: "spaces", value: NoteSyncDriveLayout.space),
            URLQueryItem(name: "q", value: "name = '\(escaped)' and trashed = false"),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "fields", value: "nextPageToken,files(\(fileFields))"),
        ]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        return request(base, path: "files", query: query)
    }

    public static func downloadRequest(fileID: String) -> URLRequest {
        request(base, path: "files/\(pathComponent(fileID))", query: [URLQueryItem(name: "alt", value: "media")])
    }

    /// The bytes of `range` only, so a recording part downloads a piece at a
    /// time and shows how far it got.
    public static func downloadRequest(fileID: String, range: Range<Int64>) -> URLRequest {
        var request = downloadRequest(fileID: fileID)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        return request
    }

    /// How many bytes a piece of a ranged download asks for.
    public static let downloadPieceSize: Int64 = 4 * 1024 * 1024

    /// The whole file's size from a ranged reply's `Content-Range`
    /// ("bytes 0-4194303/52428800"), nil when it doesn't say.
    public static func totalBytes(contentRange: String?) -> Int64? {
        guard let contentRange, let slash = contentRange.lastIndex(of: "/") else { return nil }
        return Int64(contentRange[contentRange.index(after: slash)...])
    }

    /// The most content a one-request (multipart) upload carries. A note's
    /// file is far smaller; a recording part goes up with a resumable upload.
    public static let multipartLimit = 5_000_000

    public struct ContentTooLarge: Error, Equatable {
        public let byteCount: Int
    }

    /// A new file in the folder, its metadata and content in one request.
    /// Content over `multipartLimit` throws `ContentTooLarge`.
    public static func createRequest(
        name: String,
        appProperties: [String: String],
        content: Data,
        contentType: String,
        boundary: String = "quill-\(UUID().uuidString)"
    ) throws -> URLRequest {
        guard content.count <= multipartLimit else { throw ContentTooLarge(byteCount: content.count) }
        var request = request(uploadBase, path: "files", query: [
            URLQueryItem(name: "uploadType", value: "multipart"),
            URLQueryItem(name: "fields", value: fileFields),
        ])
        request.httpMethod = "POST"
        let metadata = try JSONSerialization.data(
            withJSONObject: ["name": name, "parents": [NoteSyncDriveLayout.space], "appProperties": appProperties],
            options: [.sortedKeys]
        )
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadata)
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
        body.append(content)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        return request
    }

    /// Reads one file's name, properties, and version, without its content.
    public static func metadataRequest(fileID: String) -> URLRequest {
        request(base, path: "files/\(pathComponent(fileID))", query: [URLQueryItem(name: "fields", value: fileFields)])
    }

    /// Replaces a file's content and its properties.
    public static func updateRequest(
        fileID: String,
        appProperties: [String: String],
        content: Data,
        contentType: String,
        boundary: String = "quill-\(UUID().uuidString)"
    ) throws -> URLRequest {
        guard content.count <= multipartLimit else { throw ContentTooLarge(byteCount: content.count) }
        var request = request(uploadBase, path: "files/\(pathComponent(fileID))", query: [
            URLQueryItem(name: "uploadType", value: "multipart"),
            URLQueryItem(name: "fields", value: fileFields),
        ])
        request.httpMethod = "PATCH"
        let metadata = try JSONSerialization.data(withJSONObject: ["appProperties": appProperties], options: [.sortedKeys])
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".utf8))
        body.append(metadata)
        body.append(Data("\r\n--\(boundary)\r\nContent-Type: \(contentType)\r\n\r\n".utf8))
        body.append(content)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        request.setValue("multipart/related; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        return request
    }

    // MARK: Resumable uploads

    /// The most bytes one resumable chunk carries: a multiple of 256 KiB,
    /// as Drive asks of every chunk but the last.
    public static let chunkSize = 8 * 256 * 1024

    /// Starts a resumable upload of a new file. The reply's `Location`
    /// header (`resumableSessionURL(from:)`) is where the chunks go.
    public static func resumableCreateRequest(
        name: String,
        appProperties: [String: String],
        contentType: String,
        byteCount: Int64
    ) throws -> URLRequest {
        var request = request(uploadBase, path: "files", query: [
            URLQueryItem(name: "uploadType", value: "resumable"),
            URLQueryItem(name: "fields", value: fileFields),
        ])
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["name": name, "parents": [NoteSyncDriveLayout.space], "appProperties": appProperties],
            options: [.sortedKeys]
        )
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue(contentType, forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue(String(byteCount), forHTTPHeaderField: "X-Upload-Content-Length")
        return request
    }

    public static func resumableSessionURL(from response: HTTPURLResponse) -> URL? {
        (response.value(forHTTPHeaderField: "Location")).flatMap(URL.init(string:))
    }

    /// The bytes from `offset` to send next, of `total`. The caller reads
    /// that range of the file (at most `chunkSize`) and sends it as the body.
    public static func chunkRequest(sessionURL: URL, offset: Int64, length: Int64, total: Int64) -> URLRequest {
        var request = URLRequest(url: sessionURL)
        request.httpMethod = "PUT"
        request.setValue(String(length), forHTTPHeaderField: "Content-Length")
        if length > 0 {
            request.setValue("bytes \(offset)-\(offset + length - 1)/\(total)", forHTTPHeaderField: "Content-Range")
        } else {
            request.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
        }
        return request
    }

    /// Asks how much of an interrupted upload Drive has.
    public static func uploadStatusRequest(sessionURL: URL, total: Int64) -> URLRequest {
        chunkRequest(sessionURL: sessionURL, offset: 0, length: 0, total: total)
    }

    public enum ChunkReply: Equatable, Sendable {
        /// Drive has the bytes before this offset; send the rest from here.
        case next(offset: Int64)
        /// The upload finished; the file as Drive saved it.
        case finished(NoteSyncDriveLayout.File)
    }

    /// Reads a chunk's (or a status request's) reply. Nil for a failure:
    /// read it with `failure(status:body:)`.
    public static func chunkReply(status: Int, range: String?, body: Data) -> ChunkReply? {
        if status == 308 {
            // "bytes=0-524287": the last byte Drive has. No header: none yet.
            guard let range, let dash = range.lastIndex(of: "-"),
                  let last = Int64(range[range.index(after: dash)...]) else { return .next(offset: 0) }
            return .next(offset: last + 1)
        }
        if (200..<300).contains(status), let file = try? decodeFile(body) { return .finished(file) }
        return nil
    }

    /// Who is signed in: the account's email, to show beside Sync, and
    /// Drive's stable ID for the person, so signing in to another account
    /// reads as an account change. Allowed with `drive.appdata` alone.
    public static func aboutRequest() -> URLRequest {
        request(base, path: "about", query: [URLQueryItem(name: "fields", value: "user(emailAddress,permissionId)")])
    }

    public struct Account: Equatable, Sendable {
        public let email: String?
        public let permissionID: String?

        public init(email: String?, permissionID: String?) {
            self.email = email
            self.permissionID = permissionID
        }
    }

    public static func decodeAbout(_ data: Data) throws -> Account {
        struct Reply: Decodable {
            struct User: Decodable {
                let emailAddress: String?
                let permissionId: String?
            }
            let user: User?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return Account(email: reply.user?.emailAddress, permissionID: reply.user?.permissionId)
    }

    public static func deleteRequest(fileID: String) -> URLRequest {
        var request = request(base, path: "files/\(pathComponent(fileID))", query: [])
        request.httpMethod = "DELETE"
        return request
    }

    /// Adds the access token, as every request needs it.
    public static func authorized(_ request: URLRequest, accessToken: String) -> URLRequest {
        var request = request
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Replies

    public struct StartPageToken: Decodable, Equatable, Sendable {
        public let startPageToken: String
    }

    public struct FileList: Decodable, Equatable, Sendable {
        public let files: [NoteSyncDriveLayout.File]
        public let nextPageToken: String?
    }

    public struct Change: Equatable, Sendable {
        public let fileID: String
        /// The file is gone (deleted, trashed, or no longer reachable).
        public let removed: Bool
        public let file: NoteSyncDriveLayout.File?
    }

    public struct ChangeList: Equatable, Sendable {
        public let changes: [Change]
        /// Another page follows: ask with it.
        public let nextPageToken: String?
        /// The last page: save it for the next read.
        public let newStartPageToken: String?
    }

    public static func decodeStartPageToken(_ data: Data) throws -> String {
        try JSONDecoder().decode(StartPageToken.self, from: data).startPageToken
    }

    public static func decodeFileList(_ data: Data) throws -> FileList {
        try JSONDecoder().decode(FileList.self, from: data)
    }

    public static func decodeFile(_ data: Data) throws -> NoteSyncDriveLayout.File {
        try JSONDecoder().decode(NoteSyncDriveLayout.File.self, from: data)
    }

    /// Drive's RFC 3339 times, with or without fractional seconds.
    static func readTime(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    public static func decodeChangeList(_ data: Data) throws -> ChangeList {
        struct Reply: Decodable {
            struct Item: Decodable {
                struct File: Decodable {
                    let id: String
                    let name: String
                    let appProperties: [String: String]?
                    let version: String?
                    let modifiedTime: String?
                    let trashed: Bool?
                }
                let fileId: String
                let removed: Bool?
                let file: File?
            }
            let changes: [Item]
            let nextPageToken: String?
            let newStartPageToken: String?
        }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return ChangeList(
            changes: reply.changes.map { item in
                let trashed = item.file?.trashed ?? false
                let removed = (item.removed ?? false) || trashed || item.file == nil
                let file = removed ? nil : item.file.map {
                    NoteSyncDriveLayout.File(
                        id: $0.id,
                        name: $0.name,
                        appProperties: $0.appProperties ?? [:],
                        version: $0.version.flatMap { Int64($0) },
                        modifiedTime: $0.modifiedTime.flatMap(readTime)
                    )
                }
                return Change(fileID: item.fileId, removed: removed, file: file)
            },
            nextPageToken: reply.nextPageToken,
            newStartPageToken: reply.newStartPageToken
        )
    }

    // MARK: Errors

    /// What a failed reply means for sync.
    public enum Failure: Equatable, Sendable {
        /// The person's Drive is full: uploads wait (first in `NoteSyncProblem`).
        case storageFull
        /// Too many requests, or Drive is having trouble: try again later.
        case retryLater
        /// The access token expired: refresh it and try once more.
        case tokenExpired
        /// Access was taken away or never given: the account needs attention.
        case accountNeedsAttention
        /// The file isn't there (deleted by another device meanwhile).
        case notFound
        /// The saved page token isn't accepted: list everything again.
        case pageTokenInvalid
        case other(status: Int)
    }

    /// Reads a reply's status and Drive's error body (`error.errors[].reason`).
    public static func failure(status: Int, body: Data?) -> Failure? {
        guard !(200..<300).contains(status) else { return nil }
        let items = Self.errorItems(in: body)
        let reasons = Set(items.compactMap(\.reason))
        // Only the person's own storage is "full". `quotaExceeded` and the
        // rest of `usageLimits` are request limits that pass with time.
        if reasons.contains("storageQuotaExceeded") { return .storageFull }
        let isUsageLimit = items.contains { $0.domain == "usageLimits" }
            || !reasons.isDisjoint(with: ["quotaExceeded", "rateLimitExceeded", "userRateLimitExceeded", "dailyLimitExceeded", "sharingRateLimitExceeded", "backendError"])
        if isUsageLimit || status == 429 || status >= 500 {
            return .retryLater
        }
        switch status {
        case 401: return .tokenExpired
        case 403: return .accountNeedsAttention
        case 404: return .notFound
        case 400 where items.contains(where: { $0.location == "pageToken" }):
            return .pageTokenInvalid
        default: return .other(status: status)
        }
    }

    struct ErrorItem: Decodable {
        let domain: String?
        let reason: String?
        let location: String?
    }

    static func errorItems(in body: Data?) -> [ErrorItem] {
        struct Reply: Decodable {
            struct Body: Decodable { let errors: [ErrorItem]? }
            let error: Body?
        }
        guard let body, let reply = try? JSONDecoder().decode(Reply.self, from: body) else { return [] }
        return reply.error?.errors ?? []
    }

    // MARK: Helpers

    static func request(_ base: URL, path: String, query: [URLQueryItem]) -> URLRequest {
        // `path` is already percent-encoded (a file ID goes through `pathComponent`).
        var components = URLComponents(string: base.absoluteString + "/" + path)!
        if !query.isEmpty {
            components.queryItems = query
            // `+` is a space in a query; Drive's `q` needs it written out.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return URLRequest(url: components.url!)
    }

    static let asciiIDCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

    static func pathComponent(_ fileID: String) -> String {
        // ASCII only, so the URL built from it always parses whatever a
        // reply names (`.alphanumerics` would keep letters like "é").
        fileID.addingPercentEncoding(withAllowedCharacters: asciiIDCharacters) ?? ""
    }
}

extension NoteSyncDriveLayout.File: Decodable {
    private enum CodingKeys: String, CodingKey { case id, name, appProperties, version, modifiedTime }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            appProperties: try container.decodeIfPresent([String: String].self, forKey: .appProperties) ?? [:],
            // Drive writes int64 values as strings.
            version: try container.decodeIfPresent(String.self, forKey: .version).flatMap { Int64($0) },
            modifiedTime: try container.decodeIfPresent(String.self, forKey: .modifiedTime).flatMap(NoteSyncDriveAPI.readTime)
        )
    }
}
