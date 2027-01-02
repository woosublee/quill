import Foundation
import QuillNoteSyncCore

@main
struct NoteSyncDriveLayoutTests {
    static var failures = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failures += 1
            print("FAIL: \(message)")
        }
    }

    static func fixture() -> [String: Any] {
        let url = URL(fileURLWithPath: "Packages/QuillNoteSyncCore/Fixtures/drive-layout.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fatalError("Couldn't read the Drive layout fixture; run from the repository root.")
        }
        return object
    }

    static func item(_ json: Any?) -> NoteSyncDriveLayout.Item? {
        guard let json = json as? [String: Any], let kind = json["kind"] as? String else { return nil }
        switch kind {
        case "format": return .format
        case "note": return UUID(uuidString: json["note"] as! String).map { .note($0) }
        case "audio":
            let note = UUID(uuidString: json["note"] as! String)!
            return .audio(NoteAudioPartID(noteID: note, key: json["key"] as! String, index: json["index"] as! Int))
        default: return nil
        }
    }

    static func main() {
        testNamesMatchFixture()
        testNamesRoundTrip()
        testFormatFile()
        testDuplicatesMatchFixture()
        testProperties()
        testDestinationRawValues()
        testPlaceMoveBlocks()
        testShortStatusKeys()
        if failures > 0 {
            print("NoteSyncDriveLayoutTests: \(failures) failure(s)")
            exit(1)
        }
        print("NoteSyncDriveLayoutTests passed")
    }

    static func testShortStatusKeys() {
        let lines: [NoteSyncLine] = [.syncing(.init(up: 1, down: 2)), .offline, .storageFull, .accountNeedsAttention,
                                     .couldNotReachICloud, .couldNotSync, .notesFailed(3)]
        let keys = lines.compactMap(\.shortCopyKey) + lines.compactMap(\.shortDetailCopyKey)
        expect(keys.count == 7 && Set(keys) == Set(NoteSyncLine.allShortCopyKeys), "every short key is listed once")
        expect(NoteSyncLine.upToDate(nil).shortCopyKey == nil && NoteSyncLine.waitingForWiFi(1).shortCopyKey == nil,
               "up to date and Wi-Fi keep their own line")
        expect(Set(NoteSyncDriveCopy.allKeys).count == NoteSyncDriveCopy.allKeys.count, "no Drive key twice")
    }

    static func testPlaceMoveBlocks() {
        typealias M = NoteSyncPlaceMove
        func blocked(_ chosen: NoteSyncDestination, left: Bool = false, otherAccounts: Bool = false, only: Int? = 0) -> M.Blocked? {
            M.blocked(moving: .iCloud, to: chosen, audioLeft: left, audioLeftOnlyInOtherAccounts: otherAccounts, recordingsOnlyInLast: only)
        }
        expect(blocked(.iCloud, left: true, only: nil) == nil, "the same place is never blocked")
        expect(blocked(.googleDrive) == nil, "nothing left and nothing only there moves")
        expect(blocked(.googleDrive, left: true, only: 3) == .audioLeft, "left audio comes first")
        expect(blocked(.googleDrive, left: true, otherAccounts: true) == nil, "audio left only in another account doesn't hold the place")
        expect(blocked(.googleDrive, only: nil) == .cannotCheck, "an unreadable count blocks")
        expect(blocked(.googleDrive, only: 2) == .recordingsOnlyInPlace, "recordings only in the last place block")
        expect(Set(M.allCopyKeys).count == 6, "a key per reason and place")
        expect(M.copyKey(.recordingsOnlyInPlace, last: .googleDrive).contains("only in Google Drive, not on this device"), "names the last place")
    }

    static func testNamesMatchFixture() {
        let fixture = fixture()
        expect(fixture["format"] as? Int == NoteSyncDriveLayout.format, "format number")
        for entry in fixture["names"] as! [[String: Any]] {
            let name = entry["name"] as! String
            let expected = item(entry["item"] as Any?)
            expect(NoteSyncDriveLayout.item(named: name) == expected, "item for \(name)")
        }
    }

    static func testNamesRoundTrip() {
        let note = UUID()
        expect(NoteSyncDriveLayout.item(named: NoteSyncDriveLayout.noteFileName(note)) == .note(note), "note name round trip")
        let part = NoteAudioPartID(noteID: note, key: "fedcba9876543210", index: 0)
        expect(NoteSyncDriveLayout.item(named: NoteSyncDriveLayout.audioFileName(part)) == .audio(part), "audio name round trip")
    }

    static func testFormatFile() {
        let content = NoteSyncDriveLayout.formatFileContent()
        expect(NoteSyncDriveLayout.format(of: content) == 1, "format file reads back")
        expect(NoteSyncDriveLayout.format(of: Data("{\"format\":2}".utf8)) == 2, "a later format reads as itself")
        expect(NoteSyncDriveLayout.format(of: Data("nope".utf8)) == nil, "an unreadable format file is nil")
        expect(NoteSyncDriveLayout.format(of: Data("{\"format\":true}".utf8)) == nil, "a Boolean is not a format")
        expect(NoteSyncDriveLayout.format(of: Data("{\"format\":1.5}".utf8)) == nil, "a fraction is not a format")
        expect(NoteSyncDriveLayout.format(of: Data("{\"format\":\"1\"}".utf8)) == nil, "a string is not a format")
    }

    static func testDuplicatesMatchFixture() {
        let json = fixture()["duplicates"] as! [String: Any]
        let files = (json["files"] as! [[String: String]]).map { NoteSyncDriveLayout.File(id: $0["id"]!, name: $0["name"]!) }
        // The order a listing comes in doesn't change the choice.
        for order in [files, files.reversed()] {
            let sorted = NoteSyncDriveLayout.sort(Array(order))
            for (name, id) in json["kept"] as! [String: String] {
                let item = NoteSyncDriveLayout.item(named: name)!
                expect(sorted.kept[item]?.id == id, "kept \(name)")
            }
            for (name, ids) in json["extra"] as! [String: [String]] {
                let item = NoteSyncDriveLayout.item(named: name)!
                expect(sorted.extra[item]?.map(\.id) == ids, "extra \(name)")
            }
            expect(sorted.extra.count == (json["extra"] as! [String: Any]).count, "only duplicated items have extras")
            expect(sorted.unknown.map(\.id) == json["unknown"] as! [String], "unknown files left alone")
        }
    }

    static func testProperties() {
        let note = UUID()
        let props = NoteSyncDriveLayout.noteProperties(note, schemaVersion: 3)
        expect(props == ["kind": "note", "note": note.uuidString, "schema": "3"], "note properties")
        let part = NoteAudioPartID(noteID: note, key: "fedcba9876543210", index: 1)
        expect(NoteSyncDriveLayout.audioProperties(part, count: 4) == ["kind": "audio", "note": note.uuidString, "key": "fedcba9876543210", "index": "1", "count": "4"], "audio properties")
        expect(NoteSyncDriveLayout.formatProperties == ["kind": "format"], "format properties")
    }

    static func testDestinationRawValues() {
        // Saved in settings and read by the Dart apps: keep these values.
        expect(NoteSyncDestination.iCloud.rawValue == "icloud", "iCloud raw value")
        expect(NoteSyncDestination.googleDrive.rawValue == "google-drive", "Google Drive raw value")
    }
}
