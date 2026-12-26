import Foundation
import QuillNoteSyncCore

/// The sequence both apps turn sync on with. `SyncTurnOnTests` runs it with
/// the Mac's controller and two windows.
@main
@MainActor
struct NoteSyncPlaceTurnOnTests {
    static func main() async {
        await testICloudAsksForNoAccount()
        await testDriveKeepsTheNewAccountAndPlace()
        await testAFailedTurnOnPutsBothBack()
        await testAFailedTurnOnForgetsAFirstAccount()
        await testAnEarlierAccountThatCantBeKeptIsForgotten()
        await testAnAccountThatCantBeKeptChangesNothing()
        await testASignInThatFailsOrIsCancelled()
        await testASignInThatNoLongerCounts()
        await testAPlaceTheControllerSetsIsLeftToIt()
        print("NoteSyncPlaceTurnOnTests passed")
    }

    private static func testICloudAsksForNoAccount() async {
        let app = App(place: .googleDrive, account: "in use")
        let outcome = await app.run(.iCloud, stillCounts: { preconditionFailure("only a sign-in waits") })
        precondition(outcome == .answered(true) && app.log == ["place icloud"])
        app.turnsOn = false
        app.place = .googleDrive
        app.log = []
        let failed = await app.run(.iCloud)
        precondition(failed == .answered(false) && app.log == ["place icloud", "place google-drive"], "no account is touched")
        precondition(app.account == "in use")
    }

    private static func testDriveKeepsTheNewAccountAndPlace() async {
        let app = App(account: "earlier")
        let outcome = await app.run(.googleDrive)
        precondition(outcome == .answered(true) && app.place == .googleDrive && app.account == "new")
        precondition(app.log == ["sign in", "asked", "keep new", "place google-drive"], "\(app.log)")
    }

    private static func testAFailedTurnOnPutsBothBack() async {
        let app = App(account: "earlier")
        app.turnsOn = false
        let outcome = await app.run(.googleDrive)
        precondition(outcome == .answered(false) && app.place == .iCloud && app.account == "earlier")
        precondition(app.log.suffix(2) == ["place icloud", "keep earlier"], "\(app.log)")
    }

    private static func testAFailedTurnOnForgetsAFirstAccount() async {
        let app = App()
        app.turnsOn = false
        _ = await app.run(.googleDrive)
        precondition(app.place == .iCloud && app.account == nil && app.log.last == "forget")
    }

    private static func testAnEarlierAccountThatCantBeKeptIsForgotten() async {
        let app = App(account: "earlier")
        app.turnsOn = false
        app.cannotKeep = "earlier"
        _ = await app.run(.googleDrive)
        precondition(app.account == nil && app.log.last == "forget", "the new account doesn't stay")
    }

    private static func testAnAccountThatCantBeKeptChangesNothing() async {
        let app = App(account: "earlier")
        app.cannotKeep = "new"
        let outcome = await app.run(.googleDrive)
        precondition(outcome == .signInFailed && app.place == .iCloud && app.account == "earlier")
        precondition(app.log == ["sign in", "asked"], "\(app.log)")
    }

    private static func testASignInThatFailsOrIsCancelled() async {
        let app = App(account: "earlier")
        app.signInError = URLError(.notConnectedToInternet)
        let failed = await app.run(.googleDrive)
        precondition(failed == .signInFailed)
        app.signInError = CancellationError()
        let cancelled = await app.run(.googleDrive)
        precondition(cancelled == .cancelled)
        // The page may answer a cancelled wait with another error, or with
        // an account.
        for error in [URLError(.cancelled) as Error, nil] {
            app.signInError = error
            let task = Task { await app.run(.googleDrive) }
            task.cancel()
            let outcome = await task.value
            precondition(outcome == .cancelled)
        }
        precondition(app.place == .iCloud && app.account == "earlier" && Set(app.log) == ["sign in"], "\(app.log)")
    }

    private static func testASignInThatNoLongerCounts() async {
        let app = App(account: "earlier")
        let outcome = await app.run(.googleDrive, stillCounts: { false })
        precondition(outcome == .cancelled && app.account == "earlier" && app.log == ["sign in"])
    }

    private static func testAPlaceTheControllerSetsIsLeftToIt() async {
        let app = App(account: "earlier")
        app.turnsOn = false
        app.keepsPlace = false
        let outcome = await app.run(.googleDrive)
        precondition(outcome == .answered(false) && app.account == "earlier")
        precondition(app.log == ["sign in", "asked", "keep new", "keep earlier"], "\(app.log)")
    }

    @MainActor
    final class App {
        var place: NoteSyncDestination
        var account: String?
        var turnsOn = true, keepsPlace = true
        var cannotKeep: String?
        var signInError: Error?
        var log: [String] = []

        init(place: NoteSyncDestination = .iCloud, account: String? = nil) {
            self.place = place
            self.account = account
        }

        private static func drive(_ name: String) -> GoogleDriveAccount {
            GoogleDriveAccount(
                token: .init(accessToken: "synthetic", refreshToken: "synthetic", expiresAt: .distantFuture, accountEmail: name),
                email: name, permissionID: "0123"
            )
        }

        func run(
            _ destination: NoteSyncDestination, stillCounts: (@MainActor () -> Bool)? = nil
        ) async -> NoteSyncPlaceTurnOn.Outcome<Bool> {
            await NoteSyncPlaceTurnOn.run(
                destination,
                accounts: .init(
                    signIn: {
                        self.log.append("sign in")
                        if let error = self.signInError { throw error }
                        return Self.drive("new")
                    },
                    saved: { self.account.map(Self.drive) },
                    keep: {
                        if $0.email == self.cannotKeep { throw CocoaError(.fileWriteUnknown) }
                        self.account = $0.email
                        self.log.append("keep \($0.email ?? "")")
                    },
                    forget: {
                        self.account = nil
                        self.log.append("forget")
                    }
                ),
                place: keepsPlace ? .init(current: { self.place }, set: {
                    self.place = $0
                    self.log.append("place \($0.rawValue)")
                }) : nil,
                stillCounts: {
                    if let stillCounts { return stillCounts() }
                    self.log.append("asked")
                    return true
                },
                turnOn: { change in
                    try change.prepare()
                    if !self.turnsOn { change.undo() }
                    return self.turnsOn
                }
            )
        }
    }
}
