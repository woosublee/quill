import Foundation
import QuillNoteSyncCore

/// The Mac's sign-in for Drive sync (woosublee/quill#1008): Google's page
/// in the browser, through a loopback address, with the client bundled
/// with the app. The account, its Keychain item, and the token refresh are
/// shared with the iPhone (`QuillNoteSyncCore`).
extension GoogleDriveAuth {
    /// Runs Google's sign-in in the browser, through a loopback address,
    /// and reads who signed in. Nothing is saved here.
    static func signIn(
        clientID: String,
        clientSecret: String,
        open: @escaping @MainActor (URL) -> Void,
        transport: @escaping Transport = { try await GoogleOAuth.defaultTransport($0, $1) }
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

    /// Takes Quill's access away from the account, as Turn Off asks. A
    /// failure (offline) leaves it to the person's Google settings; the
    /// token is removed from this Mac either way.
    static func revoke(_ token: GoogleCalendarOAuthToken, transport: @escaping Transport = { try await GoogleOAuth.defaultTransport($0, $1) }) async {
        var components = URLComponents(string: "https://oauth2.googleapis.com/revoke")!
        components.queryItems = [URLQueryItem(name: "token", value: token.refreshToken ?? token.accessToken)]
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        _ = try? await transport(request, Data((components.percentEncodedQuery ?? "").utf8))
    }
}
