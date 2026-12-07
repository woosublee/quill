import Foundation

/// Several Google accounts for calendars (#929). Each account has its own
/// sign-in, calendar selection, and status; this file holds the parts that
/// don't touch the network or the Keychain directly.

/// The key an account is filed under: its primary calendar's ID, which is
/// the account's address.
enum GoogleCalendarAccountKey {
    /// A connection from before #929. Nothing about it was stored, so it is
    /// filed under this key until its calendar list names the account.
    static let legacy = "legacy"

    static func make(primaryCalendarID: String?) -> String? {
        guard let id = primaryCalendarID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        return id.lowercased()
    }
}

/// What is saved for an account, in display order.
struct GoogleCalendarAccountRecord: Codable, Equatable {
    static let storageKey = "google_calendar_accounts"

    var id: String
    var email: String?
    var selectedCalendarIDs: Set<String>

    static func load(from defaults: UserDefaults) -> [GoogleCalendarAccountRecord]? {
        guard let data = defaults.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode([GoogleCalendarAccountRecord].self, from: data)
    }

    static func save(_ records: [GoogleCalendarAccountRecord], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// An account as the app shows it: what is saved, plus its status.
struct GoogleCalendarAccountState: Equatable {
    var record: GoogleCalendarAccountRecord
    var lastErrorMessage: String?
    var health: GoogleCalendarHealth

    init(record: GoogleCalendarAccountRecord, lastErrorMessage: String? = nil, health: GoogleCalendarHealth = .unknown) {
        self.record = record
        self.lastErrorMessage = lastErrorMessage
        self.health = health
    }

    var id: String { record.id }
    var email: String? { record.email }
    var selectedCalendarIDs: Set<String> {
        get { record.selectedCalendarIDs }
        set { record.selectedCalendarIDs = newValue }
    }
}

/// Moves a connection from before #929 into the account list.
enum GoogleCalendarAccountMigration {
    static let legacyMetadataKey = "google_calendar_connection_metadata"
    static let legacySelectionKey = "google_calendar_selected_ids"

    static func run(defaults: UserDefaults) -> [GoogleCalendarAccountRecord] {
        if let saved = GoogleCalendarAccountRecord.load(from: defaults) {
            return saved
        }
        guard defaults.object(forKey: legacyMetadataKey) != nil else { return [] }
        let selection = Set(defaults.stringArray(forKey: legacySelectionKey) ?? [])
        let records = [GoogleCalendarAccountRecord(id: GoogleCalendarAccountKey.legacy, email: nil, selectedCalendarIDs: selection)]
        // The list is written before the old keys go, so a crash in between
        // runs the migration again.
        GoogleCalendarAccountRecord.save(records, to: defaults)
        defaults.removeObject(forKey: legacyMetadataKey)
        defaults.removeObject(forKey: legacySelectionKey)
        return records
    }
}

enum GoogleCalendarSignInOutcome: Equatable {
    /// A new row.
    case added
    /// The account was already connected; its sign-in was replaced.
    case refreshedExisting
    /// A connection from before #929 learned its account.
    case adoptedByLegacy
}

enum GoogleCalendarAccountList {
    /// The list after `accountKey` signed in. `replacing` is the account
    /// whose Reconnect started it, if any. Only a legacy account becomes
    /// whatever account signs in; any other different account is added.
    static func applySignIn(
        _ records: [GoogleCalendarAccountRecord],
        accountKey: String,
        email: String?,
        replacing: String?
    ) -> (records: [GoogleCalendarAccountRecord], outcome: GoogleCalendarSignInOutcome) {
        var records = records
        let legacyIndex = replacing == GoogleCalendarAccountKey.legacy
            ? records.firstIndex { $0.id == GoogleCalendarAccountKey.legacy }
            : nil
        if let existing = records.firstIndex(where: { $0.id == accountKey }) {
            if let email { records[existing].email = email }
            if let legacyIndex {
                records[existing].selectedCalendarIDs.formUnion(records[legacyIndex].selectedCalendarIDs)
                records.remove(at: legacyIndex)
            }
            return (records, .refreshedExisting)
        }
        if let legacyIndex {
            records[legacyIndex].id = accountKey
            records[legacyIndex].email = email
            return (records, .adoptedByLegacy)
        }
        records.append(GoogleCalendarAccountRecord(id: accountKey, email: email, selectedCalendarIDs: []))
        return (records, .added)
    }

    static func removing(_ key: String, from records: [GoogleCalendarAccountRecord]) -> [GoogleCalendarAccountRecord] {
        records.filter { $0.id != key }
    }
}

/// Writes a sign-in in an order a crash can't leave half done: the token
/// under its key, then the list, then the old Keychain item.
struct GoogleCalendarTokenKeychain {
    /// Saves a token under a Keychain account name.
    var save: (GoogleCalendarOAuthToken, String) throws -> Void
    /// Deletes the item with a Keychain account name.
    var delete: (String) -> Void

    static let live = GoogleCalendarTokenKeychain(
        save: { token, account in try GoogleCalendarTokenStore.save(token, keychainAccount: account) },
        delete: { account in GoogleCalendarTokenStore.delete(keychainAccount: account) }
    )

    /// `previousKey` is the key the account was filed under before this
    /// sign-in (a legacy account learning its key), never another account.
    static func commit(
        token: GoogleCalendarOAuthToken,
        records: [GoogleCalendarAccountRecord],
        previousKey: String?,
        newKey: String,
        defaults: UserDefaults,
        keychain: GoogleCalendarTokenKeychain
    ) throws {
        try keychain.save(token, GoogleCalendarTokenStore.keychainAccount(forAccountKey: newKey))
        GoogleCalendarAccountRecord.save(records, to: defaults)
        if let previousKey, previousKey != newKey {
            keychain.delete(GoogleCalendarTokenStore.keychainAccount(forAccountKey: previousKey))
        }
    }
}
