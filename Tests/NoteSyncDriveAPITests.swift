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
        testFindEscapesTheName()
        testCreateBody()
        testUpdateAndDelete()
        testAuthorized()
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
        expect(query(NoteSyncDriveAPI.listRequest(pageToken: "p2"))["pageToken"] == "p2", "next list page")
        let download = NoteSyncDriveAPI.downloadRequest(fileID: "1Za")
        expect(download.url?.absoluteString == "https://www.googleapis.com/drive/v3/files/1Za?alt=media", "download URL")
        expect(download.httpMethod == "GET", "download is a GET")
    }

    static func testFindEscapesTheName() {
        let request = NoteSyncDriveAPI.findRequest(name: "it's+a\\name.json")
        expect(query(request)["q"] == "name = 'it\\'s+a\\\\name.json' and trashed = false", "find query escapes quotes and backslashes")
        expect(request.url?.absoluteString.contains("%2B") == true, "a plus in the query is written out")
        expect(query(request)["spaces"] == "appDataFolder", "find stays in the folder")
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
        expect(request.url?.absoluteString == "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name,appProperties", "create URL")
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
    }

    static func testAuthorized() {
        let request = NoteSyncDriveAPI.authorized(NoteSyncDriveAPI.startPageTokenRequest(), accessToken: "tok")
        expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer tok", "bearer token")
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
