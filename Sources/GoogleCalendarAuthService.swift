#if canImport(AppKit)
import AppKit
#endif
import Foundation
import Network
import QuillNoteSyncCore

struct GoogleCalendarAuthService {
    typealias PKCEPair = GoogleOAuth.PKCEPair
    typealias OAuthError = GoogleOAuth.OAuthError
    typealias Transport = GoogleOAuth.Transport

    static let scopes = [
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "https://www.googleapis.com/auth/calendar.events.readonly"
    ]

    static func makePKCEPair() -> PKCEPair {
        GoogleOAuth.makePKCEPair()
    }

    static func makePKCEPair(randomBytes: (Int) throws -> Data) throws -> PKCEPair {
        try GoogleOAuth.makePKCEPair(randomBytes: randomBytes)
    }

    static func challenge(for verifier: String) -> String {
        GoogleOAuth.challenge(for: verifier)
    }

    static func authorizationURL(
        clientID: String,
        callbackURL: URL,
        codeChallenge: String,
        state: String,
        scopes: [String] = scopes
    ) -> URL {
        GoogleOAuth.authorizationURL(clientID: clientID, callbackURL: callbackURL, codeChallenge: codeChallenge, state: state, scopes: scopes)
    }

    #if canImport(AppKit)
    static func openAuthorizationPage(
        clientID: String,
        callbackURL: URL,
        codeChallenge: String,
        state: String,
        scopes: [String] = scopes
    ) {
        NSWorkspace.shared.open(
            authorizationURL(
                clientID: clientID,
                callbackURL: callbackURL,
                codeChallenge: codeChallenge,
                state: state,
                scopes: scopes
            )
        )
    }
    #endif

    final class LoopbackReceiver: @unchecked Sendable {
        private var listener: NWListener?
        private var codeContinuation: CheckedContinuation<String, Error>?
        private var callbackURLContinuation: CheckedContinuation<URL, Error>?
        private var pendingResult: Result<String, Error>?
        private var callbackURL: URL?
        private var timeoutWorkItem: DispatchWorkItem?
        private var isStarted = false
        private var didComplete = false
        private let state: String
        private let lock = NSLock()
        private let queue = DispatchQueue(label: "GoogleCalendarAuthService.LoopbackReceiver")

        init(state: String) throws {
            self.state = state
            listener = try NWListener(using: .tcp, on: .any)
        }

        func start(timeoutSeconds: TimeInterval = 120) {
            guard !isStarted else { return }
            isStarted = true
            listener?.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    guard let self, let port = self.listener?.port, port.rawValue != 0 else {
                        self?.complete(.failure(OAuthError.requestFailed))
                        return
                    }
                    self.markReady(port: port)
                case .failed, .cancelled:
                    self?.complete(.failure(OAuthError.requestFailed))
                default:
                    break
                }
            }
            listener?.newConnectionHandler = { [weak self] connection in
                self?.handle(connection)
            }
            let timeoutWorkItem = DispatchWorkItem { [weak self] in
                self?.complete(.failure(OAuthError.requestFailed))
            }
            self.timeoutWorkItem = timeoutWorkItem
            queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: timeoutWorkItem)
            listener?.start(queue: queue)
        }

        func waitForCallbackURL() async throws -> URL {
            try Task.checkCancellation()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    switch registerCallbackURL(continuation) {
                    case .success(let callbackURL):
                        continuation.resume(returning: callbackURL)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    case nil:
                        break
                    }
                }
            } onCancel: { [weak self] in
                self?.cancel()
            }
        }

        func waitForCode() async throws -> String {
            try Task.checkCancellation()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    switch registerCode(continuation) {
                    case .success(let code):
                        continuation.resume(returning: code)
                    case .failure(let error):
                        continuation.resume(throwing: error)
                    case nil:
                        break
                    }
                }
            } onCancel: { [weak self] in
                self?.cancel()
            }
        }

        func cancel() {
            let continuations: (CheckedContinuation<String, Error>?, CheckedContinuation<URL, Error>?) = lock.withLock {
                guard !didComplete else { return (nil, nil) }
                didComplete = true
                let codeContinuation = self.codeContinuation
                let callbackURLContinuation = self.callbackURLContinuation
                self.codeContinuation = nil
                self.callbackURLContinuation = nil
                pendingResult = nil
                return (codeContinuation, callbackURLContinuation)
            }
            cleanup()
            continuations.0?.resume(throwing: CancellationError())
            continuations.1?.resume(throwing: CancellationError())
        }

        private func registerCallbackURL(_ continuation: CheckedContinuation<URL, Error>) -> Result<URL, Error>? {
            lock.withLock {
                if let callbackURL {
                    return .success(callbackURL)
                }
                if didComplete {
                    return .failure(OAuthError.requestFailed)
                }
                callbackURLContinuation = continuation
                return nil
            }
        }

        private func registerCode(_ continuation: CheckedContinuation<String, Error>) -> Result<String, Error>? {
            lock.withLock {
                if let pendingResult {
                    self.pendingResult = nil
                    return pendingResult
                }
                if didComplete {
                    return .failure(OAuthError.requestFailed)
                }
                codeContinuation = continuation
                return nil
            }
        }

        private func markReady(port: NWEndpoint.Port) {
            let callbackURL = URL(string: "http://127.0.0.1:\(port.rawValue)/oauth2callback")!
            let continuation: CheckedContinuation<URL, Error>? = lock.withLock {
                guard !didComplete else { return nil }
                self.callbackURL = callbackURL
                let continuation = callbackURLContinuation
                callbackURLContinuation = nil
                return continuation
            }
            continuation?.resume(returning: callbackURL)
        }

        private func handle(_ connection: NWConnection) {
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, _ in
                guard let self else { return }
                guard let data,
                      let request = String(data: data, encoding: .utf8),
                      let firstLine = request.components(separatedBy: "\r\n").first,
                      let url = Self.url(from: firstLine),
                      let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      let queryItems = components.queryItems,
                      let code = Self.singleValue(named: "code", in: queryItems),
                      let callbackState = Self.singleValue(named: "state", in: queryItems),
                      callbackState == state,
                      !code.isEmpty else {
                    sendResponse("400 Bad Request", body: "Google sign-in failed.", on: connection)
                    complete(.failure(OAuthError.requestFailed))
                    return
                }
                sendResponse("200 OK", body: "You can return to Quill.", on: connection)
                complete(.success(code))
            }
        }

        private func complete(_ result: Result<String, Error>) {
            let continuations: (CheckedContinuation<String, Error>?, CheckedContinuation<URL, Error>?) = lock.withLock {
                guard !didComplete else { return (nil, nil) }
                didComplete = true
                let codeContinuation = self.codeContinuation
                let callbackURLContinuation = self.callbackURLContinuation
                self.codeContinuation = nil
                self.callbackURLContinuation = nil
                if codeContinuation == nil {
                    pendingResult = result
                }
                return (codeContinuation, callbackURLContinuation)
            }
            cleanup()
            if let callbackURLContinuation = continuations.1 {
                switch result {
                case .success:
                    callbackURLContinuation.resume(throwing: OAuthError.requestFailed)
                case .failure(let error):
                    callbackURLContinuation.resume(throwing: error)
                }
            }
            guard let codeContinuation = continuations.0 else { return }
            switch result {
            case .success(let code):
                codeContinuation.resume(returning: code)
            case .failure(let error):
                codeContinuation.resume(throwing: error)
            }
        }

        private func cleanup() {
            timeoutWorkItem?.cancel()
            timeoutWorkItem = nil
            listener?.cancel()
            listener = nil
        }

        private func sendResponse(_ status: String, body: String, on connection: NWConnection) {
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\n\r\n<html><body>\(body)</body></html>"
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
        }

        private static func singleValue(named name: String, in items: [URLQueryItem]) -> String? {
            let values = items.filter { $0.name == name }
            guard values.count == 1 else { return nil }
            return values[0].value
        }

        private static func url(from requestLine: String) -> URL? {
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else { return nil }
            return URL(string: "http://127.0.0.1\(parts[1])")
        }
    }

    static func exchangeCode(
        clientID: String,
        clientSecret: String,
        code: String,
        codeVerifier: String,
        redirectURI: String,
        transport: @escaping Transport = { try await GoogleOAuth.defaultTransport($0, $1) }
    ) async throws -> GoogleCalendarOAuthToken {
        try await GoogleOAuth.exchangeCode(
            clientID: clientID,
            clientSecret: clientSecret,
            code: code,
            codeVerifier: codeVerifier,
            redirectURI: redirectURI,
            transport: transport
        )
    }

    static func refreshToken(
        clientID: String,
        clientSecret: String,
        token: GoogleCalendarOAuthToken,
        transport: @escaping Transport = { try await GoogleOAuth.defaultTransport($0, $1) }
    ) async throws -> GoogleCalendarOAuthToken {
        try await GoogleOAuth.refreshToken(clientID: clientID, clientSecret: clientSecret, token: token, transport: transport)
    }
}

extension GoogleOAuth.OAuthError: @retroactive LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .missingRefreshToken:
            return "Google Calendar refresh token is missing."
        case .requestFailed:
            return "Google Calendar OAuth request failed."
        case .response(let error, let description):
            if error == "invalid_request", description == "client_secret is missing" {
                return "Google Calendar OAuth failed: this client ID is being treated as a web OAuth client. Create a Google OAuth Desktop app client and paste that client ID, then reconnect."
            }
            guard let description, !description.isEmpty else {
                return "Google Calendar OAuth failed: \(error)"
            }
            return "Google Calendar OAuth failed: \(error) — \(description)"
        }
    }
}
