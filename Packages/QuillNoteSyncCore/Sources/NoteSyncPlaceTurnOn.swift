import Foundation

/// Turning sync on in the chosen place, for both apps' settings and setup
/// (#1007, #1029): Google Drive signs in first, and a turn-on that fails
/// puts back the place and the Google account from before. Each app checks
/// that sync can move there (`NoteSyncPlaceMove`) as the button is pressed,
/// and keeps its controller, its sign-in page, and what it says.
@MainActor
public enum NoteSyncPlaceTurnOn {
    /// Signing in to Google, and the one Drive account the app keeps.
    public struct Accounts {
        let signIn: @MainActor () async throws -> GoogleDriveAccount
        let saved: @MainActor () -> GoogleDriveAccount?
        let keep: @MainActor (GoogleDriveAccount) throws -> Void
        let forget: @MainActor () -> Void

        public init(
            signIn: @escaping @MainActor () async throws -> GoogleDriveAccount,
            saved: @escaping @MainActor () -> GoogleDriveAccount?,
            keep: @escaping @MainActor (GoogleDriveAccount) throws -> Void,
            forget: @escaping @MainActor () -> Void
        ) {
            self.signIn = signIn
            self.saved = saved
            self.keep = keep
            self.forget = forget
        }
    }

    /// Where the app keeps the chosen place.
    public struct Place {
        let current: @MainActor () -> NoteSyncDestination
        let set: @MainActor (NoteSyncDestination) -> Void

        public init(
            current: @escaping @MainActor () -> NoteSyncDestination,
            set: @escaping @MainActor (NoteSyncDestination) -> Void
        ) {
            self.current = current
            self.set = set
        }
    }

    /// What turning on needs set first. The app's controller calls
    /// `prepare` as it takes the turn, and `undo` when turning on failed,
    /// before anyone else can start; neither waits.
    @MainActor
    public final class Change {
        private let destination: NoteSyncDestination
        private let account: GoogleDriveAccount?
        private let accounts: Accounts
        private let place: Place?
        private var previous: NoteSyncDestination?
        private var previousAccount: GoogleDriveAccount?

        init(to destination: NoteSyncDestination, account: GoogleDriveAccount?, accounts: Accounts, place: Place?) {
            self.destination = destination
            self.account = account
            self.accounts = accounts
            self.place = place
        }

        /// Keeps the new account, then the place. When the account can't be
        /// kept it throws, and nothing changed.
        public func prepare() throws {
            previous = place?.current()
            if let account {
                previousAccount = accounts.saved()
                try accounts.keep(account)
            }
            place?.set(destination)
        }

        /// Puts back what `prepare` replaced.
        public func undo() {
            if let previous { place?.set(previous) }
            guard account != nil else { return }
            // One kept while sync is off still deletes what was left there.
            if let previousAccount, (try? accounts.keep(previousAccount)) != nil { return }
            accounts.forget()
        }
    }

    public enum Outcome<Answer> {
        /// The sign-in was cancelled, or no longer counted once it finished:
        /// nothing changed.
        case cancelled
        /// Signing in failed, or its account couldn't be kept.
        case signInFailed
        /// What the app's controller said of turning on.
        case answered(Answer)
    }

    /// `place` is nil when the app's controller sets the place, and puts it
    /// back, itself. `stillCounts` is asked once a sign-in finished: the
    /// choice may have closed meanwhile, or the place may no longer be free
    /// to change. `turnOn` runs the controller with the change; an error
    /// from `prepare` may go through it.
    public static func run<Answer>(
        _ destination: NoteSyncDestination,
        accounts: Accounts,
        place: Place?,
        stillCounts: @MainActor () -> Bool,
        turnOn: @MainActor (Change) async throws -> Answer
    ) async -> Outcome<Answer> {
        var account: GoogleDriveAccount?
        if destination == .googleDrive {
            do {
                account = try await accounts.signIn()
            } catch {
                return error is CancellationError || Task.isCancelled ? .cancelled : .signInFailed
            }
            guard !Task.isCancelled, stillCounts() else { return .cancelled }
        }
        do {
            return .answered(try await turnOn(Change(to: destination, account: account, accounts: accounts, place: place)))
        } catch {
            return .signInFailed
        }
    }
}

extension NoteSyncPlaceTurnOn.Outcome: Equatable where Answer: Equatable {}
extension NoteSyncPlaceTurnOn.Outcome: Sendable where Answer: Sendable {}
