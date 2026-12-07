import Foundation

/// Several Google accounts for calendars (#929). Accounts are invented.
@main
struct GoogleCalendarAccountsTests {
    static func main() throws {
        testKeyIsTrimmedLowercasedPrimaryID()
        testMigrationMovesLegacyConnection()
        testMigrationIsANoOpWithoutLegacyConnection()
        testMigrationDropsCorruptMetadata()
        testMigrationReadsSavedAccountsFirst()
        testSignInAddsNewAccount()
        testSignInToExistingAccountRefreshes()
        testLegacyIsAdoptedByAnyAccount()
        testLegacyMergesIntoExistingAccount()
        testLegacyReconnectToAnotherAccountAddsIt()
        testReconnectToDifferentAccountAdds()
        try testCommitOrder()
        testOrphanedLegacyItemIsRemoved()
        testKeychainAccountNames()
        try testMergeKeepsTheAccountsOwnToken()
        testCompleteness()
        testReadIsCurrentOnlyForTheSameAccounts()
        testPendingReconnectFollowsRekey()
        testCancelledSignInIsNotAnError()
        testFailedSignInMessage()
        print("GoogleCalendarAccountsTests passed")
    }

    typealias Record = GoogleCalendarAccountRecord

    static func freshDefaults(_ name: String) -> UserDefaults {
        let suite = "GoogleCalendarAccountsTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }

    static func testKeyIsTrimmedLowercasedPrimaryID() {
        precondition(GoogleCalendarAccountKey.make(primaryCalendarID: "  Me@Example.com ") == "me@example.com")
        precondition(GoogleCalendarAccountKey.make(primaryCalendarID: nil) == nil)
        precondition(GoogleCalendarAccountKey.make(primaryCalendarID: "  ") == nil)
    }

    static func testMigrationMovesLegacyConnection() {
        let defaults = freshDefaults("migrate")
        defaults.set(Data(#"{"accountEmail":"me@example.com"}"#.utf8), forKey: "google_calendar_connection_metadata")
        // Saved as JSON, the way AppState.saveStringSet writes it.
        defaults.set(Data(#"["primary-cal","team-cal"]"#.utf8), forKey: "google_calendar_selected_ids")
        let records = GoogleCalendarAccountMigration.run(defaults: defaults)
        let expected = [Record(id: "legacy", email: "me@example.com", selectedCalendarIDs: ["primary-cal", "team-cal"])]
        precondition(records == expected, "\(records)")
        precondition(Record.load(from: defaults) == expected, "accounts are saved")
        precondition(defaults.object(forKey: "google_calendar_connection_metadata") == nil, "metadata removed")
        precondition(defaults.object(forKey: "google_calendar_selected_ids") == nil, "old selection removed")
    }

    static func testMigrationIsANoOpWithoutLegacyConnection() {
        let defaults = freshDefaults("noop")
        precondition(GoogleCalendarAccountMigration.run(defaults: defaults) == [])
        precondition(defaults.object(forKey: Record.storageKey) == nil, "nothing written")
    }

    /// Corrupt metadata was never a connection: it is cleared, as before.
    static func testMigrationDropsCorruptMetadata() {
        let defaults = freshDefaults("corrupt")
        defaults.set(Data("not-json".utf8), forKey: "google_calendar_connection_metadata")
        precondition(GoogleCalendarAccountMigration.run(defaults: defaults) == [])
        precondition(defaults.object(forKey: "google_calendar_connection_metadata") == nil)
        precondition(defaults.object(forKey: Record.storageKey) == nil)
    }

    static func testMigrationReadsSavedAccountsFirst() {
        let defaults = freshDefaults("saved")
        let saved = [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["a"])]
        Record.save(saved, to: defaults)
        defaults.set(Data(#"{"accountEmail":null}"#.utf8), forKey: "google_calendar_connection_metadata")
        precondition(GoogleCalendarAccountMigration.run(defaults: defaults) == saved)
    }

    static let me = Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: [])

    static func testSignInAddsNewAccount() {
        let result = GoogleCalendarAccountList.applySignIn([me], accountKey: "side@example.com", email: "side@example.com", replacing: nil)
        precondition(result.outcome == .added)
        precondition(result.records.map(\.id) == ["me@example.com", "side@example.com"])
        precondition(result.records[1].selectedCalendarIDs.isEmpty)
    }

    static func testSignInToExistingAccountRefreshes() {
        var selected = me
        selected.selectedCalendarIDs = ["a"]
        let result = GoogleCalendarAccountList.applySignIn([selected], accountKey: "me@example.com", email: "me@example.com", replacing: nil)
        precondition(result.outcome == .refreshedExisting)
        precondition(result.records == [selected])
    }

    static func testLegacyIsAdoptedByAnyAccount() {
        let legacy = Record(id: "legacy", email: nil, selectedCalendarIDs: ["a"])
        let result = GoogleCalendarAccountList.applySignIn([legacy], accountKey: "me@example.com", email: "me@example.com", replacing: "legacy")
        precondition(result.outcome == .adoptedByLegacy)
        precondition(result.records == [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["a"])])
    }

    static func testLegacyMergesIntoExistingAccount() {
        let legacy = Record(id: "legacy", email: nil, selectedCalendarIDs: ["a"])
        var existing = me
        existing.selectedCalendarIDs = ["b"]
        let result = GoogleCalendarAccountList.applySignIn([legacy, existing], accountKey: "me@example.com", email: "me@example.com", replacing: "legacy")
        precondition(result.outcome == .refreshedExisting)
        precondition(result.records == [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["a", "b"])], "\(result.records)")
    }

    /// Reconnect on a connection from before #929 that signs in to some
    /// other account adds that account; the old row stays for its own.
    /// The account is the same one when its address matches, a selected
    /// calendar is in the new list, or nothing was selected (#929 review).
    static func testLegacyReconnectToAnotherAccountAddsIt() {
        let legacy = Record(id: "legacy", email: "me@example.com", selectedCalendarIDs: ["me@example.com", "team"])
        let other = GoogleCalendarAccountList.applySignIn([legacy], accountKey: "side@example.com", email: "side@example.com", replacing: "legacy", signedInCalendarIDs: ["side@example.com"])
        precondition(other.outcome == .added, "\(other)")
        precondition(other.records.map(\.id) == ["legacy", "side@example.com"])

        let byAddress = GoogleCalendarAccountList.applySignIn([legacy], accountKey: "me@example.com", email: "me@example.com", replacing: "legacy", signedInCalendarIDs: ["me@example.com"])
        precondition(byAddress.outcome == .adoptedByLegacy)
        var unnamed = legacy
        unnamed.email = nil
        let byCalendar = GoogleCalendarAccountList.applySignIn([unnamed], accountKey: "me@example.com", email: "me@example.com", replacing: "legacy", signedInCalendarIDs: ["me@example.com", "team"])
        precondition(byCalendar.outcome == .adoptedByLegacy)
        // A known address decides: a shared calendar in another account's
        // list doesn't make it the same one (CodeRabbit #930).
        let sharedOnly = GoogleCalendarAccountList.applySignIn([legacy], accountKey: "side@example.com", email: "side@example.com", replacing: "legacy", signedInCalendarIDs: ["side@example.com", "team"])
        precondition(sharedOnly.outcome == .added, "\(sharedOnly)")
        let empty = Record(id: "legacy", email: nil, selectedCalendarIDs: [])
        let byEmpty = GoogleCalendarAccountList.applySignIn([empty], accountKey: "side@example.com", email: "side@example.com", replacing: "legacy", signedInCalendarIDs: ["side@example.com"])
        precondition(byEmpty.outcome == .adoptedByLegacy)
        // Another account already listed isn't merged with the old row.
        let listed = Record(id: "side@example.com", email: "side@example.com", selectedCalendarIDs: ["s"])
        let toListed = GoogleCalendarAccountList.applySignIn([legacy, listed], accountKey: "side@example.com", email: "side@example.com", replacing: "legacy", signedInCalendarIDs: ["side@example.com"])
        precondition(toListed.outcome == .refreshedExisting)
        precondition(toListed.records == [legacy, listed], "\(toListed.records)")
    }

    static func testReconnectToDifferentAccountAdds() {
        let result = GoogleCalendarAccountList.applySignIn([me], accountKey: "side@example.com", email: "side@example.com", replacing: "me@example.com")
        precondition(result.outcome == .added)
        precondition(result.records.map(\.id) == ["me@example.com", "side@example.com"])
    }

    struct SaveFailed: Error {}

    /// The item a connection from before #929 used stays only while an
    /// account is still filed under it; one a failed delete left behind is
    /// removed later (CodeRabbit #930).
    static func testOrphanedLegacyItemIsRemoved() {
        var calls: [String] = []
        let keychain = GoogleCalendarTokenKeychain(save: { _, _ in }, delete: { calls.append("delete \($0)") })
        GoogleCalendarTokenKeychain.removeOrphanedLegacyItem(
            records: [Record(id: GoogleCalendarAccountKey.legacy, email: nil, selectedCalendarIDs: [])],
            keychain: keychain
        )
        precondition(calls.isEmpty, "a legacy account keeps its item")
        GoogleCalendarTokenKeychain.removeOrphanedLegacyItem(
            records: [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: [])],
            keychain: keychain
        )
        precondition(calls == ["delete oauth-token"], "\(calls)")
        let failing = GoogleCalendarTokenKeychain(save: { _, _ in }, delete: { _ in throw SaveFailed() })
        GoogleCalendarTokenKeychain.removeOrphanedLegacyItem(records: [], keychain: failing)
    }

    static func testCommitOrder() throws {
        let token = GoogleCalendarOAuthToken(accessToken: "synthetic-access", refreshToken: "synthetic-refresh", expiresAt: Date(timeIntervalSince1970: 0), accountEmail: nil)
        let records = [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["a"])]

        let defaults = freshDefaults("commit")
        var calls: [String] = []
        let keychain = GoogleCalendarTokenKeychain(
            save: { _, account in
                precondition(Record.load(from: defaults) == nil, "token is saved before the records")
                calls.append("save \(account)")
            },
            delete: { account in
                precondition(Record.load(from: defaults) == records, "old item is deleted after the records")
                calls.append("delete \(account)")
            }
        )
        try GoogleCalendarTokenKeychain.commit(token: token, records: records, previousKey: "legacy", newKey: "me@example.com", defaults: defaults, keychain: keychain)
        precondition(calls == ["save oauth-token.me@example.com", "delete oauth-token"], "\(calls)")

        let sameDefaults = freshDefaults("commit-same")
        var sameCalls: [String] = []
        let sameKeychain = GoogleCalendarTokenKeychain(save: { _, account in sameCalls.append("save \(account)") }, delete: { account in sameCalls.append("delete \(account)") })
        try GoogleCalendarTokenKeychain.commit(token: token, records: records, previousKey: "me@example.com", newKey: "me@example.com", defaults: sameDefaults, keychain: sameKeychain)
        precondition(sameCalls == ["save oauth-token.me@example.com"])

        let failDefaults = freshDefaults("commit-fail")
        var failCalls: [String] = []
        let failing = GoogleCalendarTokenKeychain(save: { _, _ in throw SaveFailed() }, delete: { account in failCalls.append("delete \(account)") })
        do {
            try GoogleCalendarTokenKeychain.commit(token: token, records: records, previousKey: "legacy", newKey: "me@example.com", defaults: failDefaults, keychain: failing)
            preconditionFailure("a failed save throws")
        } catch is SaveFailed {}
        precondition(Record.load(from: failDefaults) == nil, "records untouched")
        precondition(failCalls.isEmpty, "old item kept")
    }

    /// A connection from before #929 merging into an account signed in
    /// since keeps that account's own, newer token; only the old item goes.
    static func testMergeKeepsTheAccountsOwnToken() throws {
        precondition(GoogleCalendarAccountList.keepsExistingToken(isSignIn: false, outcome: .refreshedExisting, existingStatus: .healthy))
        precondition(!GoogleCalendarAccountList.keepsExistingToken(isSignIn: true, outcome: .refreshedExisting, existingStatus: .healthy), "a sign-in's token is the newest")
        precondition(!GoogleCalendarAccountList.keepsExistingToken(isSignIn: false, outcome: .adoptedByLegacy, existingStatus: .healthy))
        // Only an own token known to work is kept over the old one that
        // just read the calendars (#929 review, CodeRabbit #930).
        precondition(!GoogleCalendarAccountList.keepsExistingToken(isSignIn: false, outcome: .refreshedExisting, existingStatus: .needsReconnect))
        precondition(!GoogleCalendarAccountList.keepsExistingToken(isSignIn: false, outcome: .refreshedExisting, existingStatus: .unknown))

        let records = [Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["a", "b"])]
        let defaults = freshDefaults("commit-keep")
        var calls: [String] = []
        let keychain = GoogleCalendarTokenKeychain(save: { _, account in calls.append("save \(account)") }, delete: { account in calls.append("delete \(account)") })
        try GoogleCalendarTokenKeychain.commit(token: nil, records: records, previousKey: "legacy", newKey: "me@example.com", defaults: defaults, keychain: keychain)
        precondition(calls == ["delete oauth-token"], "\(calls)")
        precondition(Record.load(from: defaults) == records)
    }

    struct FetchFailure: Error {}

    static func result(partial: Bool = false, fails: Bool = false, needsReconnect: Bool = false) -> GoogleAccountEventsResult {
        GoogleAccountEventsResult(accountKey: "me@example.com", selectedCalendarIDs: ["c1"], result: fails ? .failure(FetchFailure()) : .success([]), failedCalendarIDs: partial ? ["c1"] : [], needsReconnect: needsReconnect)
    }

    /// An account only the person can bring back doesn't hold up note
    /// matching for the others; a passing failure still does.
    static func testCompleteness() {
        precondition(GoogleCalendarMatchCompleteness.isComplete([result()]))
        precondition(GoogleCalendarMatchCompleteness.isComplete([result(), result(fails: true, needsReconnect: true)]))
        precondition(!GoogleCalendarMatchCompleteness.isComplete([result(), result(fails: true)]))
        precondition(!GoogleCalendarMatchCompleteness.isComplete([result(partial: true)]))
        precondition(GoogleCalendarMatchCompleteness.isComplete([]))
    }

    /// Google events read before a Disconnect, a Reconnect, or a change of
    /// calendars aren't matched to notes (CodeRabbit #930).
    static func testReadIsCurrentOnlyForTheSameAccounts() {
        let me = Record(id: "me@example.com", email: "me@example.com", selectedCalendarIDs: ["c1"])
        let read = [GoogleAccountEventsResult(accountKey: "me@example.com", selectedCalendarIDs: ["c1"], result: .success([]), failedCalendarIDs: [], needsReconnect: false, generation: 2)]
        precondition(GoogleCalendarReadCurrency.isCurrent(read, accounts: [me], generations: ["me@example.com": 2]))
        precondition(!GoogleCalendarReadCurrency.isCurrent(read, accounts: [], generations: ["me@example.com": 3]), "disconnected")
        precondition(!GoogleCalendarReadCurrency.isCurrent(read, accounts: [me], generations: ["me@example.com": 3]), "signed in again")
        var changed = me
        changed.selectedCalendarIDs = ["c1", "c2"]
        precondition(!GoogleCalendarReadCurrency.isCurrent(read, accounts: [changed], generations: ["me@example.com": 2]), "other calendars chosen")
        let side = Record(id: "side@example.com", email: "side@example.com", selectedCalendarIDs: ["s1"])
        precondition(!GoogleCalendarReadCurrency.isCurrent(read, accounts: [me, side], generations: ["me@example.com": 2]), "an account added since")
        let unselected = Record(id: "side@example.com", email: "side@example.com", selectedCalendarIDs: [])
        precondition(GoogleCalendarReadCurrency.isCurrent(read, accounts: [me, unselected], generations: ["me@example.com": 2]), "an account with nothing chosen isn't read")
    }

    /// A Reconnect started on a connection from before #929 keeps its
    /// Cancel button when that row is filed under its address meanwhile.
    static func testPendingReconnectFollowsRekey() {
        let pending = PendingGoogleSignIn(replacingAccountKey: "legacy")
        precondition(pending.movingAccount(from: "legacy", to: "me@example.com") == PendingGoogleSignIn(replacingAccountKey: "me@example.com"))
        let adding = PendingGoogleSignIn(replacingAccountKey: nil)
        precondition(adding.movingAccount(from: "legacy", to: "me@example.com") == adding, "an Add stays an Add")
        let other = PendingGoogleSignIn(replacingAccountKey: "side@example.com")
        precondition(other.movingAccount(from: "legacy", to: "me@example.com") == other)
    }

    /// Cancel stops a sign-in quietly, even when it lands during a network
    /// read, which then fails as a cancelled request.
    static func testCancelledSignInIsNotAnError() {
        precondition(GoogleSignInCancellation.isCancellation(CancellationError(), taskIsCancelled: false))
        precondition(GoogleSignInCancellation.isCancellation(URLError(.cancelled), taskIsCancelled: true))
        // A request cancelled by something else is a failure to show, or
        // the sign-in row would wait forever (#929 review).
        precondition(!GoogleSignInCancellation.isCancellation(URLError(.cancelled), taskIsCancelled: false))
        precondition(GoogleSignInCancellation.isCancellation(URLError(.timedOut), taskIsCancelled: true))
        precondition(!GoogleSignInCancellation.isCancellation(URLError(.timedOut), taskIsCancelled: false))
    }

    struct OtherFailure: LocalizedError { var errorDescription: String? { "Synthetic failure" } }

    /// A failed sign-in shows under the row its Reconnect belongs to now,
    /// which a re-key may have moved, and an account Google names no
    /// calendar for says so (#929 review).
    static func testFailedSignInMessage() {
        let moved = GoogleSignInMessage.failure(OtherFailure(), pending: PendingGoogleSignIn(replacingAccountKey: "me@example.com"), startedFor: "legacy")
        precondition(moved == GoogleSignInMessage(accountKey: "me@example.com", text: "Synthetic failure"), "\(moved)")
        let adding = GoogleSignInMessage.failure(OtherFailure(), pending: PendingGoogleSignIn(replacingAccountKey: nil), startedFor: nil)
        precondition(adding.accountKey == nil)
        let gone = GoogleSignInMessage.failure(OtherFailure(), pending: nil, startedFor: "legacy")
        precondition(gone.accountKey == "legacy", "with nothing pending it stays where it started")
        let unnamed = GoogleSignInMessage.failure(GoogleCalendarSignInError.noPrimaryCalendar, pending: nil, startedFor: nil)
        precondition(unnamed.text == "Google didn't say which account this is. Try signing in again.", unnamed.text)
    }

    static func testKeychainAccountNames() {
        precondition(GoogleCalendarTokenStore.keychainAccount(forAccountKey: "legacy") == "oauth-token")
        precondition(GoogleCalendarTokenStore.keychainAccount(forAccountKey: "me@example.com") == "oauth-token.me@example.com")
    }
}
