import CryptoKit
import Foundation
import Security

/// A Google account's OAuth token. The Mac's calendar accounts and Drive
/// sync keep it, and the iPhone's Drive sync. It is saved as JSON in the
/// Keychain, so keep its keys.
public struct GoogleOAuthToken: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date
    public var accountEmail: String?

    public init(accessToken: String, refreshToken: String?, expiresAt: Date, accountEmail: String?) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountEmail = accountEmail
    }

    public var needsRefresh: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

/// Google's OAuth requests with PKCE: the sign-in page, the code
/// exchange, and refreshing a token. Each app runs the browser and its own
/// redirect (the Mac a loopback address, the iPhone its client's URL
/// scheme). A client with no secret (an iOS client) sends none.
public enum GoogleOAuth {
    public typealias Transport = @Sendable (URLRequest, Data?) async throws -> (Data, URLResponse)

    public struct PKCEPair: Equatable, Sendable {
        public let verifier: String
        public let challenge: String
    }

    public struct SecureRandomError: LocalizedError {
        public let status: OSStatus

        public var errorDescription: String? {
            "Secure random generation failed with status \(status)"
        }
    }

    public enum OAuthError: Error, Equatable, Sendable {
        case missingRefreshToken
        case requestFailed
        /// Google's `error` and `error_description`.
        case response(String, String?)
    }

    struct TokenResponse: Decodable {
        let accessToken: String
        let expiresIn: TimeInterval
        let refreshToken: String?

        private enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case expiresIn = "expires_in"
            case refreshToken = "refresh_token"
        }
    }

    struct ErrorResponse: Decodable {
        let error: String
        let errorDescription: String?

        private enum CodingKeys: String, CodingKey {
            case error
            case errorDescription = "error_description"
        }
    }

    private static let formURLEncodedAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func makePKCEPair() -> PKCEPair {
        do {
            return try makePKCEPair(randomBytes: secureRandomBytes)
        } catch {
            preconditionFailure("Failed to generate secure random bytes for Google OAuth PKCE")
        }
    }

    public static func makePKCEPair(randomBytes: (Int) throws -> Data) throws -> PKCEPair {
        let verifier = base64URLEncoded(try randomBytes(32))
        return PKCEPair(verifier: verifier, challenge: challenge(for: verifier))
    }

    public static func challenge(for verifier: String) -> String {
        base64URLEncoded(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    public static func authorizationURL(
        clientID: String,
        callbackURL: URL,
        codeChallenge: String,
        state: String,
        scopes: [String]
    ) -> URL {
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: callbackURL.absoluteString),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "select_account consent"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        return components.url!
    }

    static func token(from response: TokenResponse, existingRefreshToken: String? = nil) -> GoogleOAuthToken {
        GoogleOAuthToken(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken ?? existingRefreshToken,
            expiresAt: Date().addingTimeInterval(response.expiresIn),
            accountEmail: nil
        )
    }

    public static func exchangeCode(
        clientID: String,
        clientSecret: String,
        code: String,
        codeVerifier: String,
        redirectURI: String,
        transport: @escaping Transport = defaultTransport
    ) async throws -> GoogleOAuthToken {
        var body = [
            "client_id": clientID,
            "code": code,
            "code_verifier": codeVerifier,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
        ]
        addClientSecret(clientSecret, to: &body)
        return token(from: try await tokenRequest(body: body, transport: transport))
    }

    public static func refreshToken(
        clientID: String,
        clientSecret: String,
        token: GoogleOAuthToken,
        transport: @escaping Transport = defaultTransport
    ) async throws -> GoogleOAuthToken {
        guard let refreshToken = token.refreshToken else {
            throw OAuthError.missingRefreshToken
        }
        var body = [
            "client_id": clientID,
            "refresh_token": refreshToken,
            "grant_type": "refresh_token",
        ]
        addClientSecret(clientSecret, to: &body)
        var refreshed = self.token(from: try await tokenRequest(body: body, transport: transport), existingRefreshToken: refreshToken)
        refreshed.accountEmail = token.accountEmail
        return refreshed
    }

    public static func defaultTransport(_ request: URLRequest, _ body: Data?) async throws -> (Data, URLResponse) {
        var request = request
        request.httpBody = body
        return try await URLSession.shared.data(for: request)
    }

    private static func addClientSecret(_ clientSecret: String, to body: inout [String: String]) {
        let trimmed = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        body["client_secret"] = trimmed
    }

    private static func tokenRequest(body: [String: String], transport: Transport) async throws -> TokenResponse {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let bodyString = body.map { key, value in
            "\(percentEncode(key))=\(percentEncode(value))"
        }.joined(separator: "&")
        let (data, response) = try await transport(request, Data(bodyString.utf8))
        guard let http = response as? HTTPURLResponse else {
            throw OAuthError.requestFailed
        }
        guard (200..<300).contains(http.statusCode) else {
            if let errorResponse = try? JSONDecoder().decode(ErrorResponse.self, from: data) {
                throw OAuthError.response(errorResponse.error, errorResponse.errorDescription)
            }
            throw OAuthError.requestFailed
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    private static func percentEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: formURLEncodedAllowed) ?? value
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw SecureRandomError(status: status)
        }
        return Data(bytes)
    }

    private static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
