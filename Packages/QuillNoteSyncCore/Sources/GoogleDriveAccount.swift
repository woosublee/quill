import Foundation
import LocalAuthentication
import Security

/// The Google account Drive sync signs in with (woosublee/quill#1008). It
/// is apart from any calendar account: its own token, asking only for
/// `drive.appdata`, and its own Keychain item.
public struct GoogleDriveAccount: Codable, Equatable, Sendable {
    public var token: GoogleOAuthToken
    public var email: String?
    /// Drive's stable ID for the person: another one after a sign-in is an
    /// account change, which clears the notes' Drive change tags.
    public var permissionID: String?

    public init(token: GoogleOAuthToken, email: String?, permissionID: String?) {
        self.token = token
        self.email = email
        self.permissionID = permissionID
    }
}

public enum GoogleDriveSignInError: Error, Equatable, Sendable {
    /// Google gave no refresh token, so sync would stop within the hour.
    case noRefreshToken
    /// Drive didn't say who signed in.
    case noAccount
}

/// What both apps' sign-ins share. Only the clients of Quill's Google
/// Cloud project are used: `appDataFolder` belongs to the project, so every
/// Quill app must sign in with that project's clients to share it. Each
/// app runs the browser itself.
public enum GoogleDriveAuth {
    public static let scopes = [NoteSyncDriveAPI.scope]

    public typealias Transport = GoogleOAuth.Transport

    /// The account a new token belongs to.
    public static func account(
        for token: GoogleOAuthToken,
        transport: @escaping Transport = GoogleOAuth.defaultTransport
    ) async throws -> GoogleDriveAccount {
        guard token.refreshToken != nil else { throw GoogleDriveSignInError.noRefreshToken }
        let request = NoteSyncDriveAPI.authorized(NoteSyncDriveAPI.aboutRequest(), accessToken: token.accessToken)
        let (data, response) = try await transport(request, nil)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let about = try? NoteSyncDriveAPI.decodeAbout(data),
              about.permissionID != nil else { throw GoogleDriveSignInError.noAccount }
        var signedIn = token
        signedIn.accountEmail = about.email
        return GoogleDriveAccount(token: signedIn, email: about.email, permissionID: about.permissionID)
    }
}

/// Where the Drive account's token is kept: one Keychain item per app.
public enum GoogleDriveTokenStore {
    public struct KeychainError: LocalizedError, Equatable {
        public let status: OSStatus

        public init(status: OSStatus) {
            self.status = status
        }

        public var errorDescription: String? {
            "Keychain error \(status)"
        }
    }

    private static let service = (Bundle.main.bundleIdentifier ?? "com.woosublee.quill") + ".google-drive"
    private static let account = "account"
    /// Writes take turns, so a refresh's `replace` can't land between a
    /// sign-in's save and its check.
    private static let lock = NSLock()

    private static func query(allowsAuthenticationUI: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if !allowsAuthenticationUI {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            query[kSecUseAuthenticationUI as String] = "fail"
        }
        return query
    }

    /// The saved account; nil when there is none (or it doesn't read). A
    /// Keychain that can't be read right now (an iPhone not yet unlocked
    /// since it started) throws, so sync tries again rather than ask the
    /// person to sign in.
    public static func read(allowsAuthenticationUI: Bool = true) throws -> GoogleDriveAccount? {
        var query = query(allowsAuthenticationUI: allowsAuthenticationUI)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(GoogleDriveAccount.self, from: data)
    }

    /// The saved account, any failure read as none: for what the screen shows.
    public static func load(allowsAuthenticationUI: Bool = true) -> GoogleDriveAccount? {
        (try? read(allowsAuthenticationUI: allowsAuthenticationUI)) ?? nil
    }

    public static func save(_ account: GoogleDriveAccount) throws {
        lock.lock()
        defer { lock.unlock() }
        let data = try JSONEncoder().encode(account)
        let query = query(allowsAuthenticationUI: true)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw KeychainError(status: status) }
        var insert = query
        insert[kSecValueData as String] = data
        #if os(iOS)
        // Sync refreshes the token in the background, while the iPhone is
        // locked.
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        let added = SecItemAdd(insert as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }

    /// Writes over the saved account only while it is still `expected`:
    /// false when there is none, so a token refreshed while the account was
    /// forgotten isn't saved again, and false when another sign-in replaced
    /// it, which stays.
    public static func replace(_ account: GoogleDriveAccount, ifStill expected: GoogleDriveAccount) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let current = try read(allowsAuthenticationUI: false),
              GoogleDriveTokens.isSame(current, expected) else { return false }
        let data = try JSONEncoder().encode(account)
        let status = SecItemUpdate(query(allowsAuthenticationUI: true) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        return true
    }

    /// An item already gone counts as deleted.
    public static func delete() throws {
        lock.lock()
        defer { lock.unlock() }
        let status = SecItemDelete(query(allowsAuthenticationUI: true) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

/// Gives the Drive engine an access token: the saved one while it is good,
/// a refreshed one when it is about to expire or Drive refused it. Calls
/// made while a refresh runs share it.
public actor GoogleDriveTokens: NoteSyncDriveTokenProvider {
    public typealias Refresh = @Sendable (GoogleOAuthToken) async throws -> GoogleOAuthToken

    /// The saved account; throws when it can't be read right now.
    private let load: @Sendable () throws -> GoogleDriveAccount?
    /// Writes the second account over the saved one while it is still the
    /// first; false when it isn't (forgotten, or another sign-in).
    private let replace: @Sendable (_ expected: GoogleDriveAccount, _ updated: GoogleDriveAccount) throws -> Bool
    private let refresh: Refresh
    /// The refresh under way, and the account it started for.
    private var refreshing: (id: UUID, account: GoogleDriveAccount, task: Task<GoogleOAuthToken, Error>)?

    public init(
        load: @escaping @Sendable () throws -> GoogleDriveAccount?,
        replace: @escaping @Sendable (_ expected: GoogleDriveAccount, _ updated: GoogleDriveAccount) throws -> Bool,
        refresh: @escaping Refresh
    ) {
        self.load = load
        self.replace = replace
        self.refresh = refresh
    }

    /// The app's: its Keychain item and its client. An iOS client has no
    /// secret: pass an empty one.
    public static func live(clientID: String, clientSecret: String) -> GoogleDriveTokens {
        GoogleDriveTokens(
            load: { try GoogleDriveTokenStore.read(allowsAuthenticationUI: false) },
            replace: { try GoogleDriveTokenStore.replace($1, ifStill: $0) },
            refresh: { try await GoogleOAuth.refreshToken(clientID: clientID, clientSecret: clientSecret, token: $0) }
        )
    }

    public func accessToken(forceRefresh: Bool) async throws -> String {
        guard let account = try Self.loaded(load) else { throw NoteSyncDriveError.signedOut }
        if !forceRefresh && !account.token.needsRefresh { return account.token.accessToken }
        let task: Task<GoogleOAuthToken, Error>
        if let refreshing, Self.isSame(refreshing.account, account) {
            task = refreshing.task
        } else {
            let id = UUID()
            task = Task { [refresh, load, replace] in
                try await Self.refreshed(account, refresh: refresh, load: load, replace: replace)
            }
            refreshing = (id, account, task)
            defer { if refreshing?.id == id { refreshing = nil } }
            _ = try? await task.value
        }
        let token = try await task.value
        // Every caller checks the account again: one signed out, or in to
        // another account, while it waited gets no token of the old one.
        guard let current = try Self.loaded(load), Self.isSame(current, account) else { throw NoteSyncDriveError.signedOut }
        return token.accessToken
    }

    /// A Keychain that can't be read now says nothing of the account.
    private static func loaded(_ load: @Sendable () throws -> GoogleDriveAccount?) throws -> GoogleDriveAccount? {
        do { return try load() } catch { throw NoteSyncDriveError.drive(.retryLater) }
    }

    static func isSame(_ a: GoogleDriveAccount, _ b: GoogleDriveAccount) -> Bool {
        a.permissionID == b.permissionID && a.token.refreshToken == b.token.refreshToken
    }

    /// One refresh, its errors read for every caller alike, saved only to
    /// the account it started for.
    private static func refreshed(
        _ account: GoogleDriveAccount,
        refresh: Refresh,
        load: @Sendable () throws -> GoogleDriveAccount?,
        replace: @Sendable (_ expected: GoogleDriveAccount, _ updated: GoogleDriveAccount) throws -> Bool
    ) async throws -> GoogleOAuthToken {
        let token: GoogleOAuthToken
        do {
            token = try await refresh(account.token)
        } catch GoogleOAuth.OAuthError.response("invalid_grant", _) {
            // Revoked, or the password changed: sign in again.
            throw NoteSyncDriveError.signedOut
        } catch GoogleOAuth.OAuthError.missingRefreshToken {
            throw NoteSyncDriveError.signedOut
        } catch let error as URLError where DriveClient.isOffline(error) {
            throw NoteSyncDriveError.offline
        } catch {
            // Google's token service failing for a moment says nothing of
            // the account.
            throw NoteSyncDriveError.drive(.retryLater)
        }
        // Signed out, or in to another account, while it ran: the old
        // account isn't written back.
        guard let current = try loaded(load), isSame(current, account) else { throw NoteSyncDriveError.signedOut }
        var updated = current
        updated.token = token
        let replaced: Bool
        do {
            replaced = try replace(current, updated)
        } catch {
            // Not kept, so the next call would refresh again: try later.
            throw NoteSyncDriveError.drive(.retryLater)
        }
        // Forgotten, or another account signed in, between the check and
        // the write.
        guard replaced else { throw NoteSyncDriveError.signedOut }
        return token
    }
}
