import Foundation
import QuillNoteCore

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

    private struct LegacyMetadata: Decodable {
        let accountEmail: String?
    }

    static func run(defaults: UserDefaults) -> [GoogleCalendarAccountRecord] {
        if let saved = GoogleCalendarAccountRecord.load(from: defaults) {
            return saved
        }
        guard let metadataData = defaults.data(forKey: legacyMetadataKey) else { return [] }
        guard let metadata = try? JSONDecoder().decode(LegacyMetadata.self, from: metadataData) else {
            // Unreadable metadata was never a connection.
            defaults.removeObject(forKey: legacyMetadataKey)
            return []
        }
        let selection = defaults.data(forKey: legacySelectionKey)
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) }
            .map(Set.init) ?? []
        let email = metadata.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let records = [GoogleCalendarAccountRecord(
            id: GoogleCalendarAccountKey.legacy,
            email: email?.isEmpty == false ? email : nil,
            selectedCalendarIDs: selection
        )]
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
    /// whose Reconnect started it, if any. A legacy account becomes the
    /// account that signs in when it is the same one (see
    /// `legacyIsSameAccount`); any other different account is added.
    /// `signedInCalendarIDs` is the new sign-in's calendar list, nil when
    /// the token is the legacy connection's own.
    static func applySignIn(
        _ records: [GoogleCalendarAccountRecord],
        accountKey: String,
        email: String?,
        replacing: String?,
        signedInCalendarIDs: Set<String>? = nil
    ) -> (records: [GoogleCalendarAccountRecord], outcome: GoogleCalendarSignInOutcome) {
        var records = records
        let legacyIndex = replacing == GoogleCalendarAccountKey.legacy
            ? records.firstIndex {
                $0.id == GoogleCalendarAccountKey.legacy
                    && legacyIsSameAccount($0, accountKey: accountKey, signedInCalendarIDs: signedInCalendarIDs)
            }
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

    /// A sign-in from the Reconnect of a connection from before #929 is the
    /// same account when its address matches the one saved. With no address
    /// saved, it is when a selected calendar is in the new list, or nothing
    /// was selected to lose; a shared calendar can't outweigh an address.
    static func legacyIsSameAccount(
        _ legacy: GoogleCalendarAccountRecord,
        accountKey: String,
        signedInCalendarIDs: Set<String>?
    ) -> Bool {
        guard let signedInCalendarIDs else { return true }
        if let address = GoogleCalendarAccountKey.make(primaryCalendarID: legacy.email) {
            return address == accountKey
        }
        return legacy.selectedCalendarIDs.isEmpty
            || !legacy.selectedCalendarIDs.isDisjoint(with: signedInCalendarIDs)
    }

    /// A connection from before #929 found to be an account already listed
    /// brings an older token than the one that account signed in with; the
    /// account keeps its own only when that one is known to work; otherwise
    /// the old one, which just read its calendars, is saved.
    static func keepsExistingToken(isSignIn: Bool, outcome: GoogleCalendarSignInOutcome, existingStatus: GoogleCalendarHealthStatus) -> Bool {
        !isSignIn && outcome == .refreshedExisting && existingStatus == .healthy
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
    /// Deletes the item with a Keychain account name; an item already gone
    /// counts as deleted.
    var delete: (String) throws -> Void

    static let live = GoogleCalendarTokenKeychain(
        save: { token, account in try GoogleCalendarTokenStore.save(token, keychainAccount: account) },
        delete: { account in try GoogleCalendarTokenStore.delete(keychainAccount: account) }
    )

    /// `previousKey` is the key the account was filed under before this
    /// sign-in (a legacy account learning its key), never another account.
    /// A nil `token` leaves the account's saved one as it is.
    static func commit(
        token: GoogleCalendarOAuthToken?,
        records: [GoogleCalendarAccountRecord],
        previousKey: String?,
        newKey: String,
        defaults: UserDefaults,
        keychain: GoogleCalendarTokenKeychain
    ) throws {
        if let token {
            try keychain.save(token, GoogleCalendarTokenStore.keychainAccount(forAccountKey: newKey))
        }
        GoogleCalendarAccountRecord.save(records, to: defaults)
        if let previousKey, previousKey != newKey {
            // The new item and the list are saved; an old item left behind
            // is never read again.
            try? keychain.delete(GoogleCalendarTokenStore.keychainAccount(forAccountKey: previousKey))
        }
    }

    /// The item a connection from before #929 used is read only while an
    /// account is filed under it. One a failed delete left behind is
    /// removed here; a failure now leaves it for the next try.
    static func removeOrphanedLegacyItem(records: [GoogleCalendarAccountRecord], keychain: GoogleCalendarTokenKeychain) {
        guard !records.contains(where: { $0.id == GoogleCalendarAccountKey.legacy }) else { return }
        try? keychain.delete(GoogleCalendarTokenStore.keychainAccount(forAccountKey: GoogleCalendarAccountKey.legacy))
    }
}

/// One account's events for an interval.
struct GoogleAccountEventsResult {
    let accountKey: String
    let selectedCalendarIDs: Set<String>
    let result: Result<[CalendarEvent], Error>
    /// Selected calendars that couldn't be read while the others were.
    let failedCalendarIDs: Set<String>
    /// Only the person can bring the account back (Reconnect).
    let needsReconnect: Bool
    /// The account's generation when the read started.
    var generation = 0
    /// The events are the last ones saved, standing in while offline.
    var isStandIn = false

    var hadPartialFailure: Bool { !failedCalendarIDs.isEmpty }

    /// The selected calendars this read covered in full.
    var readCalendarIDs: Set<String> {
        guard case .success = result else { return [] }
        return selectedCalendarIDs.subtracting(failedCalendarIDs)
    }
}

/// Whether Google was read well enough for note matching to act on
/// (#929). An account that needs reconnecting is left out, as if nothing
/// were selected in it; a passing failure makes the read incomplete, so
/// the lookup waits and tries again.
enum GoogleCalendarMatchCompleteness {
    static func isComplete(_ results: [GoogleAccountEventsResult]) -> Bool {
        results.allSatisfy { account in
            if account.needsReconnect { return true }
            guard case .success = account.result else { return false }
            return !account.hadPartialFailure
        }
    }
}

/// Whether events read from Google still belong to the accounts as they
/// are: none disconnected, signed in again, or given other calendars, and
/// none with chosen calendars added since.
enum GoogleCalendarReadCurrency {
    static func isCurrent(
        _ results: [GoogleAccountEventsResult],
        accounts: [GoogleCalendarAccountRecord],
        generations: [String: Int]
    ) -> Bool {
        let chosen = accounts.filter { !$0.selectedCalendarIDs.isEmpty }
        guard Set(chosen.map(\.id)) == Set(results.map(\.accountKey)) else { return false }
        return results.allSatisfy { result in
            chosen.first { $0.id == result.accountKey }?.selectedCalendarIDs == result.selectedCalendarIDs
                && generations[result.accountKey, default: 0] == result.generation
        }
    }
}

/// A Google sign-in waiting for the browser. `replacingAccountKey` is the
/// account whose Reconnect started it; nil when an account is being added.
struct PendingGoogleSignIn: Equatable {
    let replacingAccountKey: String?

    /// The same sign-in after the account it reconnects was filed under a
    /// new key, so its row keeps the Cancel button.
    func movingAccount(from oldKey: String, to newKey: String) -> PendingGoogleSignIn {
        replacingAccountKey == oldKey ? PendingGoogleSignIn(replacingAccountKey: newKey) : self
    }
}

/// Shown under a Google account row, or under the sign-in row when
/// `accountKey` is nil: a failed sign-in, or the note that the account was
/// already connected.
struct GoogleSignInMessage: Equatable {
    let accountKey: String?
    let text: String
}

extension GoogleSignInMessage {
    /// A failed sign-in, under the row its Reconnect belongs to now: a
    /// connection from before #929 may have been filed under its address
    /// while the browser was open.
    static func failure(_ error: Error, pending: PendingGoogleSignIn?, startedFor accountKey: String?) -> GoogleSignInMessage {
        GoogleSignInMessage(
            accountKey: pending.map(\.replacingAccountKey) ?? accountKey,
            text: error.localizedDescription
        )
    }
}

enum GoogleCalendarSignInError: LocalizedError {
    /// The calendar list had no primary calendar and the token no address,
    /// so nothing names the account.
    case noPrimaryCalendar

    var errorDescription: String? {
        switch self {
        case .noPrimaryCalendar:
            return localizedCatalogString("Google didn't say which account this is. Try signing in again.")
        }
    }
}

/// Whether a sign-in stopped because the person cancelled it. Cancel
/// during a network read surfaces as a cancelled request, which the
/// cancelled task tells apart from one cancelled by anything else.
enum GoogleSignInCancellation {
    static func isCancellation(_ error: Error, taskIsCancelled: Bool) -> Bool {
        taskIsCancelled || error is CancellationError
    }
}
