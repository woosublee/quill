import Foundation
import LocalAuthentication
import QuillNoteSyncCore
import Security

/// The Google account Drive sync signs in with (woosublee/quill#1008). It
/// is apart from the calendar's accounts: its own token, asking only for
/// `drive.appdata`, and its own Keychain item.
struct GoogleDriveAccount: Codable, Equatable {
    var token: GoogleCalendarOAuthToken
    var email: String?
    /// Drive's stable ID for the person: another one after a sign-in is an
    /// account change, which clears the notes' Drive change tags.
    var permissionID: String?
}

enum GoogleDriveSignInError: Error, Equatable {
    /// Google gave no refresh token, so sync would stop within the hour.
    case noRefreshToken
    /// Drive didn't say who signed in.
    case noAccount
}

/// Signing in, refreshing, and signing out. Only the client bundled with
/// the app is used: `appDataFolder` belongs to the Google Cloud project, so
/// every Quill app must sign in with that project's clients to share it.
enum GoogleDriveAuth {
    static let scopes = [NoteSyncDriveAPI.scope]

    typealias Transport = GoogleCalendarAuthService.Transport

    /// Runs Google's sign-in in the browser, through a loopback address,
    /// and reads who signed in. Nothing is saved here.
    static func signIn(
        clientID: String,
        clientSecret: String,
        open: @escaping @MainActor (URL) -> Void,
        transport: @escaping Transport = defaultTransport
    ) async throws -> GoogleDriveAccount {
        let pkce = GoogleCalendarAuthService.makePKCEPair()
        let state = UUID().uuidString
        let receiver = try GoogleCalendarAuthService.LoopbackReceiver(state: state)
        defer { receiver.cancel() }
        // Cancel in Settings stops the wait for the browser.
        return try await withTaskCancellationHandler {
            try await signIn(receiver: receiver, pkce: pkce, state: state, clientID: clientID, clientSecret: clientSecret, open: open, transport: transport)
        } onCancel: {
            receiver.cancel()
        }
    }

    private static func signIn(
        receiver: GoogleCalendarAuthService.LoopbackReceiver,
        pkce: GoogleCalendarAuthService.PKCEPair,
        state: String,
        clientID: String,
        clientSecret: String,
        open: @escaping @MainActor (URL) -> Void,
        transport: @escaping Transport
    ) async throws -> GoogleDriveAccount {
        try Task.checkCancellation()
        receiver.start()
        let callbackURL = try await receiver.waitForCallbackURL()
        try Task.checkCancellation()
        let page = GoogleCalendarAuthService.authorizationURL(
            clientID: clientID,
            callbackURL: callbackURL,
            codeChallenge: pkce.challenge,
            state: state,
            scopes: scopes
        )
        await open(page)
        try Task.checkCancellation()
        let code = try await receiver.waitForCode()
        let token = try await GoogleCalendarAuthService.exchangeCode(
            clientID: clientID,
            clientSecret: clientSecret,
            code: code,
            codeVerifier: pkce.verifier,
            redirectURI: callbackURL.absoluteString,
            transport: transport
        )
        return try await account(for: token, transport: transport)
    }

    /// The account a new token belongs to.
    static func account(for token: GoogleCalendarOAuthToken, transport: @escaping Transport) async throws -> GoogleDriveAccount {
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

    /// Takes Quill's access away from the account, as Turn Off asks. A
    /// failure (offline) leaves it to the person's Google settings; the
    /// token is removed from this Mac either way.
    static func revoke(_ token: GoogleCalendarOAuthToken, transport: @escaping Transport = defaultTransport) async {
        var components = URLComponents(string: "https://oauth2.googleapis.com/revoke")!
        components.queryItems = [URLQueryItem(name: "token", value: token.refreshToken ?? token.accessToken)]
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await transport(request, Data((components.percentEncodedQuery ?? "").utf8))
    }

    static func defaultTransport(_ request: URLRequest, _ body: Data?) async throws -> (Data, URLResponse) {
        var request = request
        request.httpBody = body
        return try await URLSession.shared.data(for: request)
    }
}

/// Where the Drive account's token is kept.
enum GoogleDriveTokenStore {
    private static let service = (Bundle.main.bundleIdentifier ?? "com.woosublee.quill") + ".google-drive"
    private static let account = "account"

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

    static func load(allowsAuthenticationUI: Bool = true) -> GoogleDriveAccount? {
        var query = query(allowsAuthenticationUI: allowsAuthenticationUI)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(GoogleDriveAccount.self, from: data)
    }

    static func save(_ account: GoogleDriveAccount) throws {
        let data = try JSONEncoder().encode(account)
        let query = query(allowsAuthenticationUI: true)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw GoogleCalendarTokenStore.KeychainError(status: status) }
        var insert = query
        insert[kSecValueData as String] = data
        let added = SecItemAdd(insert as CFDictionary, nil)
        guard added == errSecSuccess else { throw GoogleCalendarTokenStore.KeychainError(status: added) }
    }

    /// Writes over the saved account only: false when there is none, so a
    /// token refreshed while the account was forgotten isn't saved again.
    static func replace(_ account: GoogleDriveAccount) throws -> Bool {
        let data = try JSONEncoder().encode(account)
        let status = SecItemUpdate(query(allowsAuthenticationUI: true) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw GoogleCalendarTokenStore.KeychainError(status: status) }
        return true
    }

    /// An item already gone counts as deleted.
    static func delete() throws {
        let status = SecItemDelete(query(allowsAuthenticationUI: true) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GoogleCalendarTokenStore.KeychainError(status: status)
        }
    }
}

/// Gives the Drive engine an access token: the saved one while it is good,
/// a refreshed one when it is about to expire or Drive refused it. Calls
/// made while a refresh runs share it.
actor GoogleDriveTokens: NoteSyncDriveTokenProvider {
    typealias Refresh = @Sendable (GoogleCalendarOAuthToken) async throws -> GoogleCalendarOAuthToken

    private let load: @Sendable () -> GoogleDriveAccount?
    /// Writes over the saved account; false when there is none.
    private let replace: @Sendable (GoogleDriveAccount) throws -> Bool
    private let refresh: Refresh
    /// The refresh under way, and the account it started for.
    private var refreshing: (id: UUID, account: GoogleDriveAccount, task: Task<GoogleCalendarOAuthToken, Error>)?

    init(
        load: @escaping @Sendable () -> GoogleDriveAccount?,
        replace: @escaping @Sendable (GoogleDriveAccount) throws -> Bool,
        refresh: @escaping Refresh
    ) {
        self.load = load
        self.replace = replace
        self.refresh = refresh
    }

    /// The app's: the Keychain item and the bundled client.
    static func live(clientID: String, clientSecret: String) -> GoogleDriveTokens {
        GoogleDriveTokens(
            load: { GoogleDriveTokenStore.load(allowsAuthenticationUI: false) },
            replace: { try GoogleDriveTokenStore.replace($0) },
            refresh: { try await GoogleCalendarAuthService.refreshToken(clientID: clientID, clientSecret: clientSecret, token: $0) }
        )
    }

    func accessToken(forceRefresh: Bool) async throws -> String {
        guard let account = load() else { throw NoteSyncDriveError.signedOut }
        if !forceRefresh && !account.token.needsRefresh { return account.token.accessToken }
        let task: Task<GoogleCalendarOAuthToken, Error>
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
        guard let current = load(), Self.isSame(current, account) else { throw NoteSyncDriveError.signedOut }
        return token.accessToken
    }

    private static func isSame(_ a: GoogleDriveAccount, _ b: GoogleDriveAccount) -> Bool {
        a.permissionID == b.permissionID && a.token.refreshToken == b.token.refreshToken
    }

    /// One refresh, its errors read for every caller alike, saved only to
    /// the account it started for.
    private static func refreshed(
        _ account: GoogleDriveAccount,
        refresh: Refresh,
        load: @Sendable () -> GoogleDriveAccount?,
        replace: @Sendable (GoogleDriveAccount) throws -> Bool
    ) async throws -> GoogleCalendarOAuthToken {
        let token: GoogleCalendarOAuthToken
        do {
            token = try await refresh(account.token)
        } catch GoogleCalendarAuthService.OAuthError.response("invalid_grant", _) {
            // Revoked, or the password changed: sign in again.
            throw NoteSyncDriveError.signedOut
        } catch GoogleCalendarAuthService.OAuthError.missingRefreshToken {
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
        guard let current = load(), isSame(current, account) else { throw NoteSyncDriveError.signedOut }
        var updated = current
        updated.token = token
        let replaced: Bool
        do {
            replaced = try replace(updated)
        } catch {
            // Not kept, so the next call would refresh again: try later.
            throw NoteSyncDriveError.drive(.retryLater)
        }
        // Forgotten between the check and the write.
        guard replaced else { throw NoteSyncDriveError.signedOut }
        return token
    }
}
