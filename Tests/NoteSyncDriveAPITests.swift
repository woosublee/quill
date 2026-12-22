import Foundation
import QuillNoteSyncCore

@main
struct NoteSyncDriveAPITests {
    nonisolated(unsafe) static var failures = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    static func fixture() -> [String: Any] {
        let url = URL(fileURLWithPath: "Packages/QuillNoteSyncCore/Fixtures/drive-api.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fatalError("Couldn't read the Drive API fixture; run from the repository root.")
        }
        return object
    }

    static func json(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    static func query(_ request: URLRequest) -> [String: String] {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
    }

    static func main() {
        testRequestsStayInAppDataFolder()
        testAbout()
        testFindEscapesTheName()
        testCreateBody()
        testUpdateAndDelete()
        testAuthorized()
        testMultipartLimit()
        testResumableUpload()
        testChangesMatchFixture()
        testFileList()
        testFailuresMatchFixture()
        if failures > 0 {
            print("NoteSyncDriveAPITests: \(failures) failure(s)")
            exit(1)
        }
        print("NoteSyncDriveAPITests passed")
    }

    static func testRequestsStayInAppDataFolder() {
        expect(NoteSyncDriveAPI.scope == "https://www.googleapis.com/auth/drive.appdata", "only the app data scope")
        let start = NoteSyncDriveAPI.startPageTokenRequest()
        expect(start.url?.absoluteString == "https://www.googleapis.com/drive/v3/changes/startPageToken", "start page token URL")
        let changes = query(NoteSyncDriveAPI.changesRequest(pageToken: "t-1"))
        expect(changes["spaces"] == "appDataFolder" && changes["pageToken"] == "t-1" && changes["includeRemoved"] == "true", "changes query")
        let list = query(NoteSyncDriveAPI.listRequest(pageToken: nil))
        expect(list["spaces"] == "appDataFolder" && list["pageToken"] == nil, "first list page")
        expect(list["q"] == "trashed = false", "a listing leaves trashed files out")
        expect(query(NoteSyncDriveAPI.listRequest(pageToken: "p2"))["pageToken"] == "p2", "next list page")
        let download = NoteSyncDriveAPI.downloadRequest(fileID: "1Za")
        expect(download.url?.absoluteString == "https://www.googleapis.com/drive/v3/files/1Za?alt=media", "download URL")
        expect(download.httpMethod == "GET", "download is a GET")
    }

    static func testAbout() {
        let request = NoteSyncDriveAPI.aboutRequest()
        expect(request.url?.absoluteString == "https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,permissionId)", "about URL")
        let account = try? NoteSyncDriveAPI.decodeAbout(json(["user": ["emailAddress": "person@example.com", "permissionId": "0123"]]))
        expect(account == .init(email: "person@example.com", permissionID: "0123"), "about reply")
        expect((try? NoteSyncDriveAPI.decodeAbout(json([:]))) == .init(email: nil, permissionID: nil), "no user decodes as nobody")
    }

    static func testFindEscapesTheName() {
        let request = NoteSyncDriveAPI.findRequest(name: "it's+a\\name.json")
        expect(query(request)["q"] == "name = 'it\\'s+a\\\\name.json' and trashed = false", "find query escapes quotes and backslashes")
        expect(request.url?.absoluteString.contains("%2B") == true, "a plus in the query is written out")
        expect(query(request)["spaces"] == "appDataFolder", "find stays in the folder")
        expect(query(request)["fields"] == "nextPageToken,files(id,name,appProperties,version,modifiedTime)", "find asks for the next page")
        expect(query(NoteSyncDriveAPI.findRequest(name: "a.json", pageToken: "p2"))["pageToken"] == "p2", "next find page")
    }

    static func testCreateBody() {
        let request = try! NoteSyncDriveAPI.createRequest(
            name: "note-A.json",
            appProperties: ["kind": "note"],
            content: Data("{}".utf8),
            contentType: "application/json",
            boundary: "B"
        )
        expect(request.httpMethod == "POST", "create is a POST")
        expect(request.url?.absoluteString == "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,appProperties,version,modifiedTime", "create URL")
        expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/related; boundary=B", "create content type")
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        let expected = "--B\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n{\"appProperties\":{\"kind\":\"note\"},\"name\":\"note-A.json\",\"parents\":[\"appDataFolder\"]}\r\n--B\r\nContent-Type: application/json\r\n\r\n{}\r\n--B--\r\n"
        expect(body == expected, "create body puts the file in appDataFolder")
    }

    static func testUpdateAndDelete() {
        let update = try! NoteSyncDriveAPI.updateRequest(fileID: "1Za", appProperties: ["schema": "4"], content: Data("x".utf8), contentType: "application/octet-stream", boundary: "B")
        expect(update.httpMethod == "PATCH", "update is a PATCH")
        expect(update.url?.path == "/upload/drive/v3/files/1Za", "update URL")
        let body = String(decoding: update.httpBody!, as: UTF8.self)
        expect(body.contains("{\"appProperties\":{\"schema\":\"4\"}}") && !body.contains("parents"), "update keeps the file where it is")
        let delete = NoteSyncDriveAPI.deleteRequest(fileID: "a/b")
        expect(delete.httpMethod == "DELETE", "delete is a DELETE")
        expect(delete.url?.absoluteString == "https://www.googleapis.com/drive/v3/files/a%2Fb", "a file ID is one path component")
        let odd = NoteSyncDriveAPI.downloadRequest(fileID: "é1 ü")
        expect(odd.url?.absoluteString == "https://www.googleapis.com/drive/v3/files/%C3%A91%20%C3%BC?alt=media", "a non-ASCII file ID is encoded, not a crash")
    }

    static func testAuthorized() {
        let request = NoteSyncDriveAPI.authorized(NoteSyncDriveAPI.startPageTokenRequest(), accessToken: "tok")
        expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok", "bearer token")
    }

    static func testMultipartLimit() {
        let big = Data(count: NoteSyncDriveAPI.multipartLimit + 1)
        do {
            _ = try NoteSyncDriveAPI.createRequest(name: "n", appProperties: [:], content: big, contentType: "x")
            expect(false, "a create over the limit throws")
        } catch let error as NoteSyncDriveAPI.ContentTooLarge {
            expect(error.byteCount == big.count, "the size it refused")
        } catch { expect(false, "unexpected error") }
        expect((try? NoteSyncDriveAPI.updateRequest(fileID: "1", appProperties: [:], content: big, contentType: "x")) == nil, "an update over the limit throws")
        expect((try? NoteSyncDriveAPI.createRequest(name: "n", appProperties: [:], content: Data(count: NoteSyncDriveAPI.multipartLimit), contentType: "x")) != nil, "exactly the limit goes")
    }

    static func testResumableUpload() {
        expect(NoteSyncDriveAPI.chunkSize % (256 * 1024) == 0, "chunks are multiples of 256 KiB")
        let start = try! NoteSyncDriveAPI.resumableCreateRequest(name: "audio-x.part", appProperties: ["kind": "audio"], contentType: "application/octet-stream", byteCount: 50_000_000)
        expect(start.httpMethod == "POST" && query(start)["uploadType"] == "resumable", "resumable start")
        expect(start.value(forHTTPHeaderField: "X-Upload-Content-Length") == "50000000", "announced length")
        expect(String(decoding: start.httpBody!, as: UTF8.self).contains("\"parents\":[\"appDataFolder\"]"), "resumable file goes in the folder")
        let response = HTTPURLResponse(url: start.url!, statusCode: 200, httpVersion: nil, headerFields: ["Location": "https://www.googleapis.com/upload/drive/v3/files?upload_id=abc"])!
        let session = NoteSyncDriveAPI.resumableSessionURL(from: response)!
        expect(session.absoluteString.hasSuffix("upload_id=abc"), "session URL from Location")
        let chunk = NoteSyncDriveAPI.chunkRequest(sessionURL: session, offset: 2_097_152, length: 2_097_152, total: 5_000_000)
        expect(chunk.httpMethod == "PUT" && chunk.value(forHTTPHeaderField: "Content-Range") == "bytes 2097152-4194303/5000000", "chunk range")
        let status = NoteSyncDriveAPI.uploadStatusRequest(sessionURL: session, total: 5_000_000)
        expect(status.value(forHTTPHeaderField: "Content-Range") == "bytes */5000000", "status asks with an empty range")
        expect(NoteSyncDriveAPI.chunkReply(status: 308, range: "bytes=0-4194303", body: Data()) == .next(offset: 4_194_304), "next offset from Range")
        expect(NoteSyncDriveAPI.chunkReply(status: 308, range: nil, body: Data()) == .next(offset: 0), "no Range: start over")
        expect(NoteSyncDriveAPI.chunkReply(status: 200, range: nil, body: json(["id": "7", "name": "audio-x.part"])) == .finished(.init(id: "7", name: "audio-x.part")), "finished")
        expect(NoteSyncDriveAPI.chunkReply(status: 503, range: nil, body: Data()) == nil, "a failure is nil")
    }

    static func testChangesMatchFixture() {
        let fixture = fixture()
        for key in ["changes", "lastChanges"] {
            let entry = fixture[key] as! [String: Any]
            let list = try! NoteSyncDriveAPI.decodeChangeList(json(entry["reply"]!))
            let expected = entry["expected"] as! [String: Any]
            expect(list.nextPageToken == expected["nextPageToken"] as? String, "\(key) next page")
            expect(list.newStartPageToken == expected["newStartPageToken"] as? String, "\(key) new start token")
            let changes = expected["changes"] as! [[String: Any]]
            expect(list.changes.count == changes.count, "\(key) change count")
            for (change, want) in zip(list.changes, changes) {
                expect(change.fileID == want["fileID"] as! String, "\(key) file ID")
                expect(change.removed == want["removed"] as! Bool, "\(key) removed \(change.fileID)")
                if let name = want["name"] as? String {
                    expect(change.file?.name == name, "\(key) file name")
                    expect(change.file?.appProperties == want["appProperties"] as? [String: String], "\(key) properties")
                    expect(change.file?.version == (want["version"] as? Int).map(Int64.init), "\(key) version")
                    if let time = want["modifiedTime"] as? Double {
                        expect(abs((change.file?.modifiedTime?.timeIntervalSince1970 ?? 0) - time) < 0.001, "\(key) modified time")
                    }
                } else {
                    expect(change.file == nil, "\(key) a removed file carries nothing")
                }
            }
        }
    }

    static func testFileList() {
        let reply = json(["files": [["id": "1", "name": "quill-sync.json"], ["id": "2", "name": "note-x.json", "appProperties": ["kind": "note"]]]])
        let list = try! NoteSyncDriveAPI.decodeFileList(reply)
        expect(list.nextPageToken == nil, "last list page")
        expect(list.files == [.init(id: "1", name: "quill-sync.json"), .init(id: "2", name: "note-x.json", appProperties: ["kind": "note"])], "files")
        expect(try! NoteSyncDriveAPI.decodeStartPageToken(json(["startPageToken": "42"])) == "42", "start page token")
        expect(try! NoteSyncDriveAPI.decodeFile(json(["id": "9", "name": "n"])) == .init(id: "9", name: "n"), "one file")
        expect(try! NoteSyncDriveAPI.decodeFile(json(["id": "9", "name": "n", "version": "17"])).version == 17, "version read from Drive's string")
        expect(try! NoteSyncDriveAPI.decodeFile(json(["id": "9", "name": "n", "modifiedTime": "2026-12-22T01:02:03Z"])).modifiedTime == Date(timeIntervalSince1970: 1_797_901_323), "a time without fractions")
        let ranged = NoteSyncDriveAPI.downloadRequest(fileID: "9", range: 4..<10)
        expect(ranged.value(forHTTPHeaderField: "Range") == "bytes=4-9", "a ranged download asks for those bytes")
        expect(NoteSyncDriveAPI.totalBytes(contentRange: "bytes 0-4194303/52428800") == 52_428_800, "total size from Content-Range")
        expect(NoteSyncDriveAPI.totalBytes(contentRange: nil) == nil, "no Content-Range")
        let meta = NoteSyncDriveAPI.metadataRequest(fileID: "9")
        expect(meta.url?.absoluteString == "https://www.googleapis.com/drive/v3/files/9?fields=id,name,appProperties,version,modifiedTime", "metadata request")
    }

    static func name(_ failure: NoteSyncDriveAPI.Failure?) -> String? {
        switch failure {
        case nil: nil
        case .storageFull: "storageFull"
        case .retryLater: "retryLater"
        case .tokenExpired: "tokenExpired"
        case .accountNeedsAttention: "accountNeedsAttention"
        case .notFound: "notFound"
        case .pageTokenInvalid: "pageTokenInvalid"
        case .other(let status): "other:\(status)"
        }
    }

    static func testFailuresMatchFixture() {
        for entry in fixture()["failures"] as! [[String: Any]] {
            let status = entry["status"] as! Int
            let body: Data?
            switch entry["body"] {
            case let text as String: body = Data(text.utf8)
            case let object as [String: Any]: body = json(object)
            default: body = nil
            }
            let got = name(NoteSyncDriveAPI.failure(status: status, body: body))
            expect(got == entry["expected"] as? String, "failure for \(status): got \(got ?? "nil")")
        }
    }
}
