import Foundation
import QuillNoteSyncCore

/// Settings › Sync and setup each have a `SyncTurnOnModel` on the one
/// `NoteSyncController` (#1029). Whichever comes second changes nothing: not
/// the place, not the Google account in use.
#if !QUILL_GROUPED_TEST_RUNNER
@main
#endif
@MainActor
struct SyncTurnOnTests {
    static func main() async throws {
        try await testDriveSignInAloneTurnsOn()
        try await testSignInFinishingAfterTheOtherWindowTurnedOn()
        try await testSignInFinishingWhileTheOtherWindowTurnsOn()
        try await testICloudPressedWhileDriveStarts()
        try await testSignInFinishingWhileSyncTurnsOff()
        try await testAFailedStartPutsThePlaceBack()
        try await testAFailedStartKeepsTheAccountThatWasThere()
        try await testAnAccountThatCantBeKeptStartsNothing()
        print("SyncTurnOnTests passed")
    }

    private static func testDriveSignInAloneTurnsOn() async throws {
        let fake = try Fake()
        let settings = fake.model()
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        expect(settings.isSigningIn && !fake.controller.isEnabled, "waits for the sign-in")
        fake.finishSignIn()
        await settle()
        expect(fake.controller.isEnabled && fake.place == .googleDrive && fake.account == "new", "on, in Google Drive")
        expect(settings.turnOnFailure == nil && !settings.isStartingSync, "with nothing to say")
    }

    private static func testSignInFinishingAfterTheOtherWindowTurnedOn() async throws {
        let fake = try Fake()
        let settings = fake.model(), setup = fake.model()
        fake.account = "in use"
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        setup.startChoosing(on: .iCloud)
        setup.turnOn()
        await settle()
        expect(fake.controller.isEnabled && fake.place == .iCloud, "setup turned iCloud on")
        expect(!settings.isChoosingPlace && !settings.isSigningIn, "the other choice is over")
        fake.finishSignIn()
        await settle()
        expect(fake.place == .iCloud && fake.account == "in use", "the late sign-in changes nothing")
        expect(!settings.signInFailed && settings.turnOnFailure == nil, "and isn't an error")
    }

    private static func testSignInFinishingWhileTheOtherWindowTurnsOn() async throws {
        let fake = try Fake()
        let settings = fake.model(), setup = fake.model()
        fake.account = "in use"
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        fake.holdsZone = true
        setup.startChoosing(on: .iCloud)
        setup.turnOn()
        await settle()
        expect(fake.controller.isTurningOn && !fake.controller.isEnabled, "iCloud is still turning on")
        fake.finishSignIn()
        await settle()
        expect(fake.place == .iCloud && fake.account == "in use" && !settings.isStartingSync, "the late sign-in changes nothing")
        fake.holdsZone = false
        await settle()
        expect(fake.controller.isEnabled && fake.place == .iCloud, "iCloud goes on")
    }

    /// The other way round.
    private static func testICloudPressedWhileDriveStarts() async throws {
        let fake = try Fake()
        let settings = fake.model(), setup = fake.model()
        setup.startChoosing(on: .iCloud)
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        fake.holdsZone = true
        fake.finishSignIn()
        await settle()
        expect(fake.controller.isTurningOn && fake.place == .googleDrive, "Google Drive is turning on")
        expect(!setup.canTurnOn, "so the other window's button waits")
        // Pressed at the same moment, before the button heard of it.
        setup.turnOn()
        await settle()
        expect(fake.place == .googleDrive && fake.account == "new", "it changes nothing")
        fake.holdsZone = false
        await settle()
        expect(fake.controller.isEnabled && fake.place == .googleDrive, "Google Drive goes on")

        // Both pressed in one turn of the main actor: only one place wins.
        let both = try Fake()
        let one = both.model(), two = both.model()
        one.startChoosing(on: .iCloud)
        two.startChoosing(on: .iCloud)
        one.turnOn()
        two.turnOn()
        await settle()
        expect(both.controller.isEnabled && both.zones == 1, "turned on once")
        expect(!one.isStartingSync && !two.isStartingSync, "and neither keeps waiting")
    }

    private static func testSignInFinishingWhileSyncTurnsOff() async throws {
        let fake = try Fake(isOn: true)
        fake.account = "in use"
        fake.defaults.set(NoteSyncDestination.googleDrive.rawValue, forKey: NoteSyncDestinationPreference.key)
        let settings = fake.model()
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        // Held partway: once it is off, a sign-in may turn sync on again.
        fake.engine.holdsDelete = true
        let turningOff = Task { await fake.controller.turnOff(deleteFromICloud: true) }
        await settle()
        fake.finishSignIn()
        await settle()
        expect(fake.engine.deletesStarted == 1 && fake.controller.isEnabled, "still turning off")
        expect(fake.account == "in use" && !settings.isStartingSync, "an account isn't replaced under a sync that turns off")
        fake.engine.holdsDelete = false
        let isOff = await turningOff.value
        await settle()
        expect(isOff && !fake.controller.isEnabled && fake.account == "in use", "and it stays off")
    }

    private static func testAFailedStartPutsThePlaceBack() async throws {
        let fake = try Fake()
        fake.zoneFails = true
        let settings = fake.model()
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        fake.finishSignIn()
        await settle()
        expect(!fake.controller.isEnabled && fake.place == .iCloud && fake.account == nil, "as it was before")
        expect(settings.turnOnFailure == .unreachable && settings.failedOnDrive, "and says what failed")
    }

    /// Kept while sync is off, to delete what a Turn Off and Delete left.
    private static func testAFailedStartKeepsTheAccountThatWasThere() async throws {
        let fake = try Fake()
        fake.zoneFails = true
        fake.account = "left over"
        let setup = fake.model()
        setup.startChoosing(on: .googleDrive)
        setup.turnOn()
        await settle()
        fake.finishSignIn()
        await settle()
        expect(setup.turnOnFailure == .unreachable && fake.account == "left over", "the earlier account is back")
    }

    private static func testAnAccountThatCantBeKeptStartsNothing() async throws {
        let fake = try Fake()
        fake.keepFails = true
        let settings = fake.model()
        settings.startChoosing(on: .googleDrive)
        settings.turnOn()
        await settle()
        fake.finishSignIn()
        await settle()
        expect(settings.signInFailed && fake.place == .iCloud && fake.zones == 0 && !fake.controller.isTurningOn, "nothing started")
    }

    // MARK: Helpers

    private static func settle() async {
        for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private static func expect(_ condition: Bool, _ message: String, line: UInt = #line) {
        precondition(condition, "SyncTurnOnTests:\(line): \(message)")
    }

    @MainActor
    final class Fake {
        private static let suiteName = "SyncTurnOnTests"
        let defaults: UserDefaults
        private let store: PipelineHistoryStore
        private(set) var controller: NoteSyncController!
        let engine = AppStateNoteSyncTests.FakeEngine()
        var account: String?
        var holdsZone = false, zoneFails = false, keepFails = false, zones = 0
        private var signedIn = false
        private var signInWaits: [CheckedContinuation<Void, Never>] = []

        init(isOn: Bool = false) throws {
            defaults = UserDefaults(suiteName: Self.suiteName)!
            defaults.removePersistentDomain(forName: Self.suiteName)
            defaults.set(isOn, forKey: NoteSyncController.enabledKey)
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("quill-sync-turn-on-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            store = PipelineHistoryStore(storeURL: AppStateStorageLayout(rootDirectory: root).historyStoreURL)
            let engine = engine
            controller = NoteSyncController(
                defaults: defaults, unavailableReason: nil,
                createZone: { [unowned self] in
                    zones += 1
                    while holdsZone { try await Task.sleep(for: .milliseconds(5)) }
                    if zoneFails { throw NoteSyncTurnOnFailure.unreachable }
                },
                accountID: { "synthetic-account" },
                makeEngine: { _ in engine }
            )
            controller.attach(store: store)
        }

        var place: NoteSyncDestination { NoteSyncDestinationPreference.current(defaults) }

        func finishSignIn() {
            signedIn = true
            signInWaits.forEach { $0.resume() }
            signInWaits = []
        }

        private static func driveAccount(_ name: String) -> GoogleDriveAccount {
            GoogleDriveAccount(
                token: .init(accessToken: "synthetic", refreshToken: "synthetic", expiresAt: .distantFuture, accountEmail: name),
                email: name, permissionID: "0123"
            )
        }

        func model() -> SyncTurnOnModel {
            SyncTurnOnModel(
                controller: controller, defaults: defaults,
                // Google's page doesn't hear that the wait was cancelled.
                signInToDrive: {
                    if !self.signedIn { await withCheckedContinuation { self.signInWaits.append($0) } }
                    return Self.driveAccount("new")
                },
                savedAccount: { self.account.map(Self.driveAccount) },
                keepAccount: {
                    if self.keepFails { throw CocoaError(.fileWriteUnknown) }
                    self.account = $0.email
                },
                forgetAccount: { self.account = nil }
            )
        }
    }
}
