import Foundation
import QuillNoteSyncCore

/// Answers token refreshes, counting them, and can refuse them as Google
/// does for a revoked grant.
final class FakeRefresher: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var refuses = false
    var failsBriefly = false
    var delay: UInt64 = 0
    /// Runs while the refresh is in flight.
    var during: (() -> Void)?
    var calls: Int { lock.withLock { count } }

    func refresh(_ token: GoogleCalendarOAuthToken) async throws -> GoogleCalendarOAuthToken {
        lock.withLock { count += 1 }
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        during?()
        if failsBriefly { throw GoogleCalendarAuthService.OAuthError.requestFailed }
        if refuses { throw GoogleCalendarAuthService.OAuthError.response("invalid_grant", "Token has been expired or revoked.") }
        return GoogleCalendarOAuthToken(accessToken: "fresh-\(calls)", refreshToken: token.refreshToken, expiresAt: Date().addingTimeInterval(3600), accountEmail: token.accountEmail)
    }
}

/// Keeps the account in memory, as the Keychain would.
final class MemoryAccount: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: GoogleDriveAccount?
    init(_ account: GoogleDriveAccount?) { stored = account }
    var account: GoogleDriveAccount? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@main
struct GoogleDriveAuthTests {
    nonisolated(unsafe) static var failureCount = 0

    static func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failureCount += 1
            print("FAIL: \(message)")
        }
    }

    static func account(expiresIn: TimeInterval) -> GoogleDriveAccount {
        GoogleDriveAccount(
            token: GoogleCalendarOAuthToken(accessToken: "saved", refreshToken: "refresh", expiresAt: Date().addingTimeInterval(expiresIn), accountEmail: "person@example.com"),
            email: "person@example.com",
            permissionID: "0123"
        )
    }

    static func tokens(_ memory: MemoryAccount, _ refresher: FakeRefresher) -> GoogleDriveTokens {
        GoogleDriveTokens(
            load: { memory.account },
            replace: { expected, account in
                guard memory.account == expected else { return false }
                memory.account = account
                return true
            },
            refresh: { try await refresher.refresh($0) }
        )
    }

    static func main() async {
        await testSavedTokenWhileGood()
        await testRefreshWhenAboutToExpire()
        await testForcedRefresh()
        await testOneRefreshForManyCallers()
        await testRevokedGrantIsSignedOut()
        await testNoAccountIsSignedOut()
        await testSignOutDuringRefreshStays()
        await testBriefFailureIsNotSignedOut()
        await testJoinedCallersShareTheResult()
        await testFailedSaveIsTryLater()
        await testAccountForgottenBeforeTheWriteStaysGone()
        await testAccountReadsWhoSignedIn()
        await testRevokePostsTheToken()
        testScopesAndPage()
        testSavedAccountKeepsItsKeys()
        await testUnreadableKeychainIsTryLater()
        await testSignInDuringTheWriteStays()
        await testClientWithoutSecretSendsNone()
        if failureCount > 0 {
            print("GoogleDriveAuthTests: \(failureCount) failure(s)")
            exit(1)
        }
        print("GoogleDriveAuthTests passed")
    }

    static func testSavedTokenWhileGood() async {
        let memory = MemoryAccount(account(expiresIn: 3600))
        let refresher = FakeRefresher()
        let token = try? await tokens(memory, refresher).accessToken(forceRefresh: false)
        expect(token == "saved" && refresher.calls == 0, "a good token is used as it is")
    }

    static func testRefreshWhenAboutToExpire() async {
        let memory = MemoryAccount(account(expiresIn: 30))
        let refresher = FakeRefresher()
        let token = try? await tokens(memory, refresher).accessToken(forceRefresh: false)
        expect(token == "fresh-1", "a token about to expire is refreshed")
        expect(memory.account?.token.accessToken == "fresh-1" && memory.account?.permissionID == "0123", "and saved with the account")
    }

    static func testForcedRefresh() async {
        let memory = MemoryAccount(account(expiresIn: 3600))
        let refresher = FakeRefresher()
        let token = try? await tokens(memory, refresher).accessToken(forceRefresh: true)
        expect(token == "fresh-1", "a refused token is refreshed even if it looks good")
    }

    static func testOneRefreshForManyCallers() async {
        let memory = MemoryAccount(account(expiresIn: 0))
        let refresher = FakeRefresher()
        refresher.delay = 50_000_000
        let provider = tokens(memory, refresher)
        await withTaskGroup(of: String?.self) { group in
            for _ in 0..<5 { group.addTask { try? await provider.accessToken(forceRefresh: false) } }
            var results: [String?] = []
            for await result in group { results.append(result) }
            expect(results.allSatisfy { $0 == "fresh-1" }, "every caller gets the new token")
        }
        expect(refresher.calls == 1, "one refresh for callers at once")
    }

    static func testRevokedGrantIsSignedOut() async {
        let memory = MemoryAccount(account(expiresIn: 0))
        let refresher = FakeRefresher()
        refresher.refuses = true
        do {
            _ = try await tokens(memory, refresher).accessToken(forceRefresh: false)
            expect(false, "a revoked grant fails")
        } catch {
            expect(error as? NoteSyncDriveError == .signedOut, "a revoked grant reads as signed out")
        }
    }

    static func testNoAccountIsSignedOut() async {
        do {
            _ = try await tokens(MemoryAccount(nil), FakeRefresher()).accessToken(forceRefresh: false)
            expect(false, "no account fails")
        } catch {
            expect(error as? NoteSyncDriveError == .signedOut, "no account reads as signed out")
        }
    }

    static func testSignOutDuringRefreshStays() async {
        let memory = MemoryAccount(account(expiresIn: 0))
        let refresher = FakeRefresher()
        refresher.during = { memory.account = nil }
        do {
            _ = try await tokens(memory, refresher).accessToken(forceRefresh: false)
            expect(false, "a sign-out during the refresh fails it")
        } catch {
            expect(error as? NoteSyncDriveError == .signedOut, "read as signed out")
        }
        expect(memory.account == nil, "the old account isn't written back")
        let other = MemoryAccount(account(expiresIn: 0))
        var otherAccount = account(expiresIn: 3600)
        otherAccount.permissionID = "9999"
        refresher.during = { other.account = otherAccount }
        _ = try? await tokens(other, refresher).accessToken(forceRefresh: false)
        expect(other.account == otherAccount, "a new sign-in stays")
    }

    static func testBriefFailureIsNotSignedOut() async {
        let refresher = FakeRefresher()
        refresher.failsBriefly = true
        do {
            _ = try await tokens(MemoryAccount(account(expiresIn: 0)), refresher).accessToken(forceRefresh: false)
            expect(false, "a failed refresh fails")
        } catch {
            expect(error as? NoteSyncDriveError == .drive(.retryLater), "read as try again later")
        }
    }

    static func testJoinedCallersShareTheResult() async {
        let refresher = FakeRefresher()
        refresher.failsBriefly = true
        refresher.delay = 50_000_000
        let provider = tokens(MemoryAccount(account(expiresIn: 0)), refresher)
        let errors = await withTaskGroup(of: NoteSyncDriveError?.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    do { _ = try await provider.accessToken(forceRefresh: false); return nil } catch { return error as? NoteSyncDriveError }
                }
            }
            var all: [NoteSyncDriveError?] = []
            for await error in group { all.append(error) }
            return all
        }
        expect(errors.allSatisfy { $0 == .drive(.retryLater) }, "every caller reads a brief failure alike")
        expect(refresher.calls == 1, "one refresh")
        let memory = MemoryAccount(account(expiresIn: 0))
        let signingOut = FakeRefresher()
        signingOut.delay = 50_000_000
        signingOut.during = { memory.account = nil }
        let shared = tokens(memory, signingOut)
        let results = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<3 { group.addTask { try? await shared.accessToken(forceRefresh: false) } }
            var all: [String?] = []
            for await result in group { all.append(result) }
            return all
        }
        expect(results.allSatisfy { $0 == nil }, "no caller gets a token after a sign-out")
    }

    static func testFailedSaveIsTryLater() async {
        let memory = MemoryAccount(account(expiresIn: 0))
        let provider = GoogleDriveTokens(
            load: { memory.account },
            replace: { _, _ in throw GoogleCalendarTokenStore.KeychainError(status: -25299) },
            refresh: { try await FakeRefresher().refresh($0) }
        )
        do {
            _ = try await provider.accessToken(forceRefresh: false)
            expect(false, "an unsaved refresh fails")
        } catch {
            expect(error as? NoteSyncDriveError == .drive(.retryLater), "read as try again later")
        }
        expect(memory.account?.token.accessToken == "saved", "the account stays as it was")
    }

    /// Forgotten between the account check and the write: the refreshed
    /// token isn't written back as a new item.
    static func testAccountForgottenBeforeTheWriteStaysGone() async {
        let memory = MemoryAccount(account(expiresIn: 0))
        let provider = GoogleDriveTokens(
            load: { memory.account },
            replace: { _, _ in
                memory.account = nil
                return false
            },
            refresh: { try await FakeRefresher().refresh($0) }
        )
        do {
            _ = try await provider.accessToken(forceRefresh: false)
            expect(false, "a forgotten account gets no token")
        } catch {
            expect(error as? NoteSyncDriveError == .signedOut, "read as signed out")
        }
        expect(memory.account == nil, "nothing saved again")
    }

    /// A Keychain that can't be read right now (before the first unlock)
    /// isn't a sign-out.
    static func testUnreadableKeychainIsTryLater() async {
        let provider = GoogleDriveTokens(
            load: { throw GoogleDriveTokenStore.KeychainError(status: -25308) },
            replace: { _, _ in true },
            refresh: { try await FakeRefresher().refresh($0) }
        )
        do {
            _ = try await provider.accessToken(forceRefresh: false)
            expect(false, "an unreadable Keychain gives no token")
        } catch {
            expect(error as? NoteSyncDriveError == .drive(.retryLater), "read as try again later, not signed out")
        }
    }

    /// Another account signed in after the refresh checked the saved one:
    /// the refresh doesn't write the old account over it.
    static func testSignInDuringTheWriteStays() async {
        let old = account(expiresIn: 0)
        var other = account(expiresIn: 3600)
        other.permissionID = "4567"
        other.token.refreshToken = "other-refresh"
        let memory = MemoryAccount(other)
        let provider = GoogleDriveTokens(
            // The check still sees the old account, as it would just before
            // the sign-in's save.
            load: { old },
            replace: { expected, account in
                guard memory.account == expected else { return false }
                memory.account = account
                return true
            },
            refresh: { try await FakeRefresher().refresh($0) }
        )
        let token = try? await provider.accessToken(forceRefresh: false)
        expect(token == nil, "the old account gets no token")
        expect(memory.account == other, "the new sign-in stays")
    }

    static func reply(_ status: Int, _ object: Any, _ request: URLRequest) -> (Data, URLResponse) {
        (try! JSONSerialization.data(withJSONObject: object), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    static func testAccountReadsWhoSignedIn() async {
        let token = GoogleCalendarOAuthToken(accessToken: "new", refreshToken: "refresh", expiresAt: Date().addingTimeInterval(3600), accountEmail: nil)
        let signedIn = try? await GoogleDriveAuth.account(for: token) { request, _ in
            expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer new", "about asked with the new token")
            return reply(200, ["user": ["emailAddress": "person@example.com", "permissionId": "0123"]], request)
        }
        expect(signedIn?.email == "person@example.com" && signedIn?.permissionID == "0123", "the account is read")
        expect(signedIn?.token.accountEmail == "person@example.com", "the token names it too")
        let noRefresh = GoogleCalendarOAuthToken(accessToken: "new", refreshToken: nil, expiresAt: Date(), accountEmail: nil)
        do {
            _ = try await GoogleDriveAuth.account(for: noRefresh) { request, _ in reply(200, [:], request) }
            expect(false, "no refresh token fails")
        } catch {
            expect(error as? GoogleDriveSignInError == .noRefreshToken, "no refresh token")
        }
        do {
            _ = try await GoogleDriveAuth.account(for: token) { request, _ in reply(403, [:], request) }
            expect(false, "a refused about fails")
        } catch {
            expect(error as? GoogleDriveSignInError == .noAccount, "no account read")
        }
    }

    static func testRevokePostsTheToken() async {
        let token = GoogleCalendarOAuthToken(accessToken: "access", refreshToken: "1//refresh", expiresAt: Date(), accountEmail: nil)
        let seen = MemoryRequest()
        await GoogleDriveAuth.revoke(token) { request, body in
            seen.set(request, body)
            return reply(200, [:], request)
        }
        expect(seen.request?.url?.absoluteString == "https://oauth2.googleapis.com/revoke" && seen.request?.httpMethod == "POST", "revoke URL")
        expect(seen.body.map { String(decoding: $0, as: UTF8.self) } == "token=1//refresh", "the refresh token is revoked")
    }

    static func testScopesAndPage() {
        let page = GoogleCalendarAuthService.authorizationURL(
            clientID: "client",
            callbackURL: URL(string: "http://127.0.0.1:5000")!,
            codeChallenge: "challenge",
            state: "state",
            scopes: GoogleDriveAuth.scopes
        )
        let scope = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "scope" }?.value
        expect(scope == "https://www.googleapis.com/auth/drive.appdata", "Drive asks for its folder only")
        let calendar = GoogleCalendarAuthService.authorizationURL(
            clientID: "client",
            callbackURL: URL(string: "http://127.0.0.1:5000")!,
            codeChallenge: "challenge",
            state: "state"
        )
        let calendarScope = URLComponents(url: calendar, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "scope" }?.value
        expect(calendarScope?.contains("calendar") == true && calendarScope?.contains("drive") == false, "the calendar asks as before")
    }

    /// The Keychain holds the account as JSON from before the token moved
    /// to the shared core: it must still read, and write the same keys.
    static func testSavedAccountKeepsItsKeys() {
        let saved = #"{"token":{"accessToken":"a","refreshToken":"r","expiresAt":10,"accountEmail":"person@example.com"},"email":"person@example.com","permissionID":"0123"}"#
        let account = try? JSONDecoder().decode(GoogleDriveAccount.self, from: Data(saved.utf8))
        expect(account?.token.refreshToken == "r" && account?.permissionID == "0123", "an account saved before still reads")
        let written = account.flatMap { try? JSONEncoder().encode($0.token) }
        let keys = written.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }.map { Set($0.keys) }
        expect(keys == ["accessToken", "refreshToken", "expiresAt", "accountEmail"], "the token keeps its keys")
    }

    /// The iPhone's iOS client has no secret: a refresh sends none.
    static func testClientWithoutSecretSendsNone() async {
        let token = GoogleOAuthToken(accessToken: "old", refreshToken: "1//refresh", expiresAt: Date(), accountEmail: "person@example.com")
        let seen = MemoryRequest()
        let refreshed = try? await GoogleOAuth.refreshToken(clientID: "ios-client", clientSecret: "", token: token) { request, body in
            seen.set(request, body)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"access_token":"new","expires_in":3600}"#.utf8), response)
        }
        let body = seen.body.map { String(decoding: $0, as: UTF8.self) } ?? ""
        expect(!body.contains("client_secret") && body.contains("client_id=ios-client"), "no secret is sent for a client without one")
        expect(refreshed?.accessToken == "new" && refreshed?.refreshToken == "1//refresh" && refreshed?.accountEmail == "person@example.com", "the refresh token and email are kept")
    }
}

final class MemoryRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: (URLRequest, Data?)?
    var request: URLRequest? { lock.withLock { stored?.0 } }
    var body: Data? { lock.withLock { stored?.1 } }
    func set(_ request: URLRequest, _ body: Data?) { lock.withLock { stored = (request, body) } }
}
