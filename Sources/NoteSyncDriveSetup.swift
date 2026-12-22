import AppKit
import Foundation
import QuillNoteSyncCore

/// Where notes sync: chosen when sync is turned on (woosublee/quill#1007)
/// and kept while it is on. iCloud before anything was chosen.
enum NoteSyncDestinationPreference {
    static let key = "noteSyncDestination"

    static func current(_ defaults: UserDefaults = .standard) -> NoteSyncDestination {
        defaults.string(forKey: key).flatMap(NoteSyncDestination.init(rawValue:)) ?? .iCloud
    }

    static func set(_ destination: NoteSyncDestination, _ defaults: UserDefaults = .standard) {
        defaults.set(destination.rawValue, forKey: key)
    }
}

/// Sends Drive requests with the shared session.
struct NoteSyncDriveURLSession: NoteSyncDriveTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }
}

/// What the sync controller needs from Google Drive, beside the engine:
/// the account, sign-in and sign-out, and deletes made with no engine.
enum NoteSyncDriveSetup {
    /// The bundled client, the calendar's: `appDataFolder` belongs to its
    /// Cloud project, which every Quill app signs in with.
    static var clientID: String {
        (Bundle.main.object(forInfoDictionaryKey: "GoogleCalendarOAuthClientID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var clientSecret: String {
        (Bundle.main.object(forInfoDictionaryKey: "GoogleCalendarOAuthClientSecret") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var isConfigured: Bool { !clientID.isEmpty }

    static func tokens() -> GoogleDriveTokens {
        GoogleDriveTokens.live(clientID: clientID, clientSecret: clientSecret)
    }

    static func engine(stateURL: URL, events: NoteSyncEngineEvents) -> NoteSyncDriveEngine {
        NoteSyncDriveEngine(stateURL: stateURL, events: events, transport: NoteSyncDriveURLSession(), tokens: tokens())
    }

    /// The signed-in account, as the controller tells accounts apart. The
    /// prefix keeps it from ever matching an iCloud account's.
    static func accountID() -> String? {
        GoogleDriveTokenStore.load(allowsAuthenticationUI: false)?.permissionID.map { "drive:\($0)" }
    }

    static var signedInEmail: String? {
        GoogleDriveTokenStore.load(allowsAuthenticationUI: false)?.email
    }

    /// Turning on needs an account: Settings signs in first.
    static func checkSignedIn() throws {
        guard GoogleDriveTokenStore.load(allowsAuthenticationUI: false) != nil else {
            throw NoteSyncTurnOnFailure.signedOut
        }
    }

    /// Runs Google's sign-in in the browser. The caller keeps the account
    /// only if the sign-in still counts (it wasn't cancelled or replaced).
    static func signIn() async throws -> GoogleDriveAccount {
        try await GoogleDriveAuth.signIn(
            clientID: clientID,
            clientSecret: clientSecret,
            open: { NSWorkspace.shared.open($0) }
        )
    }

    static func keep(_ account: GoogleDriveAccount) throws {
        try GoogleDriveTokenStore.save(account)
    }

    /// Forgets the account on this Mac. Its token isn't revoked: Google
    /// revokes the whole grant to the client, which the calendar and
    /// Drive sync on other devices share.
    /// False when the Keychain kept it; the next call tries again.
    @discardableResult
    static func forgetAccount() -> Bool {
        do {
            try GoogleDriveTokenStore.delete()
            return true
        } catch {
            print("[NoteSync] Couldn't remove the Google account from the Keychain")
            return false
        }
    }

    /// Turn Off and Delete while sync is paused with no engine running.
    static func deleteAllWithoutEngine(stateURL: URL) async throws -> Bool {
        try await engine(stateURL: stateURL, events: NoteSyncEngineEvents(remoteChange: { _ in })).deleteAllFromICloud()
    }

    /// Audio a Turn Off and Delete left in Drive, deleted again while sync
    /// is off. Left alone once the folder holds a format file again:
    /// another device turned sync on there and may use it.
    static func deleteLeftoverAudio() async -> NoteSyncLeftoverAudio {
        let client = DriveClient(transport: NoteSyncDriveURLSession(), tokens: tokens())
        do {
            let files = try await client.listAll()
            if files.contains(where: { NoteSyncDriveLayout.item(of: $0) == .format }) { return .inUse }
            for file in files {
                guard case .audio? = NoteSyncDriveLayout.item(of: file) else { continue }
                do {
                    try await client.delete(fileID: file.id)
                } catch NoteSyncDriveError.drive(.notFound) {
                }
            }
            return .deleted
        } catch {
            return .failed
        }
    }
}
