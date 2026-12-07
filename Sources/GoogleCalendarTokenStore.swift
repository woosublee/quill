import Foundation
import LocalAuthentication
import Security

struct GoogleCalendarOAuthToken: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var accountEmail: String?

    var needsRefresh: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

enum GoogleCalendarTokenStore {
    private static let service = (Bundle.main.bundleIdentifier ?? "com.woosublee.quill") + ".google-calendar"
    private static let legacyAccount = "oauth-token"

    /// The Keychain account an account key's token is saved under. A
    /// connection from before #929 keeps its original item.
    static func keychainAccount(forAccountKey accountKey: String) -> String {
        accountKey == GoogleCalendarAccountKey.legacy ? legacyAccount : "\(legacyAccount).\(accountKey)"
    }

    static func itemQuery(allowsAuthenticationUI: Bool, keychainAccount: String = legacyAccount) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keychainAccount
        ]
        if !allowsAuthenticationUI {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
            query[kSecUseAuthenticationUI as String] = "fail"
        }
        return query
    }

    static func loadQuery(allowsAuthenticationUI: Bool, keychainAccount: String = legacyAccount) -> [String: Any] {
        var query = itemQuery(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return query
    }

    static func load(accountKey: String, allowsAuthenticationUI: Bool = true) -> GoogleCalendarOAuthToken? {
        load(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount(forAccountKey: accountKey))
    }

    static func load(allowsAuthenticationUI: Bool = true, keychainAccount: String = legacyAccount) -> GoogleCalendarOAuthToken? {
        let query = loadQuery(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount)
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(GoogleCalendarOAuthToken.self, from: data)
    }

    static func save(_ token: GoogleCalendarOAuthToken, accountKey: String, allowsAuthenticationUI: Bool = true) throws {
        try save(token, allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount(forAccountKey: accountKey))
    }

    static func save(_ token: GoogleCalendarOAuthToken, allowsAuthenticationUI: Bool = true, keychainAccount: String = legacyAccount) throws {
        let data = try JSONEncoder().encode(token)
        let query = itemQuery(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecSuccess { return }
        if status == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            let insertStatus = SecItemAdd(insert as CFDictionary, nil)
            guard insertStatus == errSecSuccess else {
                throw KeychainError(status: insertStatus)
            }
            return
        }
        throw KeychainError(status: status)
    }

    static func delete(accountKey: String, allowsAuthenticationUI: Bool = true) throws {
        try delete(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount(forAccountKey: accountKey))
    }

    /// An item already gone counts as deleted.
    static func delete(allowsAuthenticationUI: Bool = true, keychainAccount: String = legacyAccount) throws {
        let query = itemQuery(allowsAuthenticationUI: allowsAuthenticationUI, keychainAccount: keychainAccount)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    struct KeychainError: LocalizedError {
        let status: OSStatus

        var errorDescription: String? {
            "Keychain operation failed with status \(status)"
        }
    }
}
