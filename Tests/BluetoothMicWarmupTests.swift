import AppKit
import Combine
import Foundation
import os

@main
struct BluetoothMicWarmupTests {
    private static let headset = BluetoothMicRoute(
        input: 1, output: 2, inputUID: "headset:input", outputUID: "headset:output"
    )

    private final class Hardware: BluetoothMicHardware {
        var connected: BluetoothMicRoute? = headset
        var idle = true
        var requestSucceeds = true
        var ready = false
        var startSucceeds = true
        var releaseSucceeds = true
        var events: [String] = []

        func route(for selection: String) -> BluetoothMicRoute? {
            guard let connected, connected.matches(selection: selection, defaultInput: 1) else { return nil }
            return connected
        }

        func canBegin(_ route: BluetoothMicRoute) -> Bool { idle }
        func requestStereo(_ route: BluetoothMicRoute) -> Bool {
            events.append("request")
            return requestSucceeds
        }
        func stereoReady(_ route: BluetoothMicRoute) -> Bool { ready }
        func inputIsIdle(_ route: BluetoothMicRoute) -> Bool { idle }
        func startIdleInput(_ route: BluetoothMicRoute) -> Bool {
            events.append("start")
            return startSucceeds
        }
        func stopIdleInput() { events.append("stop") }
        func releaseStereo(_ route: BluetoothMicRoute, cancelPending: Bool) -> Bool {
            TestSupport.expectEqual(route, headset)
            events.append(cancelPending ? "cancel" : "release")
            return releaseSucceeds
        }
        var isSwitched = true
        func switchedRoute(outputUID: String) -> BluetoothMicRoute? {
            isSwitched && outputUID == headset.outputUID ? connected : nil
        }
    }

    private final class Saved {
        var output: String?
        var memory: BluetoothMicMemory {
            BluetoothMicMemory(load: { self.output }, save: { self.output = $0 })
        }
    }

    static func main() {
        TestSupport.expect(headset.matches(selection: "default", defaultInput: 1), "Follow system input")
        TestSupport.expect(!headset.matches(selection: "", defaultInput: 3), "Respect a different default")
        TestSupport.expect(headset.matches(selection: "headset:input", defaultInput: 3), "Explicit mic wins")
        let mismatch = BluetoothMicRoute(input: 1, output: 2, inputUID: "other:input", outputUID: "headset:output")
        TestSupport.expect(!mismatch.matches(selection: "default", defaultInput: 1), "Do not pair unrelated devices")

        testIdleAndOwnership()
        testActiveCaptureAndRelease()
        testRecordingDuringPreparation()
        testDisableDuringNegotiation()
        testFailures()
        testDisconnect()
        testOffNeverTouchesBluetooth()
        testRecordingWaitsForAReleaseInProgress()
        testStuckDriverDoesNotHoldTheRecording()
        testSuspendReleases()
        testSleepWaitsForTheRelease()
        testReleaseFinishesAfterTheRecording()
        testQuitDuringNegotiationChecksAgain()
        testNextLaunchGivesBackWhatQuittingCouldNot()
        testOffGivesBackAnEarlierRunsHeadset()
        print("BluetoothMicWarmupTests passed")
    }

    private static func testIdleAndOwnership() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        for selection in [nil, "built-in", "default"] {
            hw.idle = selection != "default"
            for _ in 0..<3 { session.update(selection: selection, recording: false) }
        }
        hw.idle = true
        session.update(selection: "default", recording: false)
        hw.idle = false // Another app takes the mic during the idle check.
        session.update(selection: "default", recording: false)
        session.shutdown()
        TestSupport.expectEqual(hw.events, [])

        hw.idle = true
        hw.requestSucceeds = false
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        session.shutdown()
        TestSupport.expectEqual(hw.events, ["request"])
    }

    private static func testActiveCaptureAndRelease() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        for _ in 0..<3 { session.update(selection: "default", recording: true) }
        TestSupport.expectEqual(hw.events, [])
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        TestSupport.expectEqual(hw.events, ["request"])
        hw.ready = true
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        TestSupport.expectEqual(session.status, .ready)
        session.update(selection: "default", recording: true)
        TestSupport.expectEqual(hw.events, ["request", "start"])

        // Disabling the preference or revoking permission stops the no-stream
        // client. Wait for another mic user to finish before restoring stereo.
        session.update(selection: nil, recording: false)
        session.update(selection: nil, recording: true)
        TestSupport.expectEqual(hw.events, ["request", "start", "stop"])
        hw.releaseSucceeds = false
        session.update(selection: nil, recording: false)
        TestSupport.expect(session.isReleasing, "Retry when the input is still draining")
        hw.releaseSucceeds = true
        session.update(selection: nil, recording: false)
        session.update(selection: nil, recording: false)
        TestSupport.expectEqual(hw.events, ["request", "start", "stop", "release", "release"])
        TestSupport.expect(!session.isReleasing, "Release must finish")
        TestSupport.expectEqual(session.status, .inactive)
    }

    private static func testRecordingDuringPreparation() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        let now = ContinuousClock.now
        for _ in 0..<2 { session.update(selection: "default", recording: false, now: now) }
        hw.ready = true
        hw.idle = false
        session.update(selection: "default", recording: true, now: now)
        let stopped = now.advanced(by: .seconds(5))
        session.update(selection: "default", recording: false, now: stopped)
        TestSupport.expectEqual(session.status, .busy)
        TestSupport.expectEqual(hw.events, ["request"])
        hw.idle = true
        session.update(selection: "default", recording: false, now: stopped.advanced(by: .milliseconds(200)))
        TestSupport.expectEqual(session.status, .ready)
        TestSupport.expectEqual(hw.events, ["request", "start"])

        hw.releaseSucceeds = false
        session.shutdown()
        TestSupport.expect(session.isReleasing, "Keep unresolved cleanup across sleep")
        hw.releaseSucceeds = true
        session.update(selection: nil, recording: false)
        TestSupport.expect(!session.isReleasing, "Confirm cleanup on wake even if disabled")
    }

    private static func testDisableDuringNegotiation() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        let now = ContinuousClock.now
        for _ in 0..<2 { session.update(selection: "default", recording: false, now: now) }
        for _ in 0..<3 { session.update(selection: nil, recording: false, now: now) }
        TestSupport.expectEqual(hw.events, ["request", "stop", "cancel"])
        TestSupport.expect(session.isReleasing, "An early reset cannot confirm a pending switch")
        hw.ready = true // A late switch still needs a reset.
        session.update(selection: nil, recording: false, now: now.advanced(by: .seconds(3)))
        TestSupport.expectEqual(hw.events, ["request", "stop", "cancel", "release"])
        TestSupport.expect(!session.isReleasing, "Recheck the profile after negotiation")
    }

    private static func testFailures() {
        for stereoReady in [true, false] {
            let hw = Hardware()
            let session = BluetoothMicSession(hardware: hw)
            let now = ContinuousClock.now
            hw.startSucceeds = false
            hw.ready = stereoReady
            for seconds in [0, 1, 4, 5, 6, 7] {
                session.update(selection: "default", recording: false, now: now.advanced(by: .seconds(seconds)))
            }
            TestSupport.expectEqual(session.status, .failed)
            let attempt = stereoReady ? ["request", "start"] : ["request"]
            TestSupport.expectEqual(hw.events, attempt + ["stop", stereoReady ? "release" : "cancel"])
        }
    }

    private static func testDisconnect() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        hw.ready = true
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        hw.connected = nil
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        TestSupport.expectEqual(hw.events, ["request", "start", "stop", "release"])
        hw.connected = headset
        for _ in 0..<3 { session.update(selection: "default", recording: false) }
        session.shutdown()
        session.shutdown()
        TestSupport.expectEqual(hw.events, Array(repeating: ["request", "start", "stop", "release"], count: 2).flatMap { $0 })
    }

    // MARK: Quill's queue around the session

    /// A headset that is ready at once. `gate`, when set, holds a release open.
    private final class LiveHardware: BluetoothMicHardware, @unchecked Sendable {
        private let events = OSAllocatedUnfairLock(initialState: [String]())
        let started = DispatchSemaphore(value: 0)
        let releasing = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        let holdsRelease: Bool

        init(holdsRelease: Bool = false) { self.holdsRelease = holdsRelease }

        var log: [String] { events.withLock { $0 } }
        private func add(_ event: String) { events.withLock { $0.append(event) } }

        func route(for selection: String) -> BluetoothMicRoute? { add("route"); return headset }
        func canBegin(_ route: BluetoothMicRoute) -> Bool { true }
        func requestStereo(_ route: BluetoothMicRoute) -> Bool { add("request"); return true }
        func stereoReady(_ route: BluetoothMicRoute) -> Bool { true }
        func inputIsIdle(_ route: BluetoothMicRoute) -> Bool { true }
        func startIdleInput(_ route: BluetoothMicRoute) -> Bool { add("start"); started.signal(); return true }
        func stopIdleInput() { add("stop") }
        func releaseStereo(_ route: BluetoothMicRoute, cancelPending: Bool) -> Bool {
            releasing.signal()
            if holdsRelease { gate.wait() }
            add("release")
            return true
        }
        func switchedRoute(outputUID: String) -> BluetoothMicRoute? { headset }
    }

    private static func waitFor(_ semaphore: DispatchSemaphore, _ message: String) {
        TestSupport.expect(semaphore.wait(timeout: .now() + 10) == .success, message)
    }

    private static func testOffNeverTouchesBluetooth() {
        let hw = LiveHardware()
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: nil, recording: false)
        warmup.update(selection: nil, recording: true)
        let done = DispatchSemaphore(value: 0)
        warmup.suspend { done.signal() }
        waitFor(done, "Quitting finishes with the setting off")
        TestSupport.expectEqual(hw.log, [])
    }

    private static func testRecordingWaitsForAReleaseInProgress() {
        let hw = LiveHardware(holdsRelease: true)
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: "default", recording: false)
        waitFor(hw.started, "The microphone is kept ready")
        warmup.update(selection: nil, recording: false)
        waitFor(hw.releasing, "Turning it off gives the headset back")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { hw.gate.signal() }
        warmup.update(selection: nil, recording: true)
        TestSupport.expect(hw.log.contains("release"), "The release is finished before the recording starts")
        hw.gate.signal()
    }

    private static func testStuckDriverDoesNotHoldTheRecording() {
        let hw = LiveHardware(holdsRelease: true)
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: "default", recording: false)
        waitFor(hw.started, "The microphone is kept ready")
        warmup.update(selection: nil, recording: false)
        waitFor(hw.releasing, "The release started")
        // The driver answers only after this returns, so a wait without a
        // limit would never end.
        warmup.update(selection: "default", recording: true)
        TestSupport.expect(!hw.log.contains("release"), "The recording didn't wait for the driver")
        hw.gate.signal()
        hw.gate.signal()
    }

    private static func testSleepWaitsForTheRelease() {
        let hw = LiveHardware()
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: "default", recording: false)
        waitFor(hw.started, "The microphone is kept ready")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        TestSupport.expect(hw.log.contains("release"), "The headset is given back before the Mac sleeps")
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        waitFor(hw.started, "Waking gets it ready again")
    }

    /// Setup opened during a recording: nothing is selected, then it ends.
    private static func testReleaseFinishesAfterTheRecording() {
        let hw = LiveHardware()
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: "default", recording: false)
        waitFor(hw.started, "The microphone is kept ready")
        let refreshed = DispatchSemaphore(value: 0)
        let watch = warmup.status.dropFirst().sink { if $0 == .releasing { refreshed.signal() } }
        // The first only begins the release; the next would finish it.
        for _ in 0..<2 {
            warmup.update(selection: nil, recording: true)
            waitFor(refreshed, "The update was handled")
        }
        TestSupport.expect(!hw.log.contains("release"), "Not under a recording")
        warmup.update(selection: nil, recording: false)
        waitFor(hw.releasing, "The headset is given back once the recording ends")
        watch.cancel()
    }

    private static func testQuitDuringNegotiationChecksAgain() {
        let hw = Hardware()
        let session = BluetoothMicSession(hardware: hw)
        for _ in 0..<2 { session.update(selection: "default", recording: false) }
        session.shutdown(quitting: true)
        TestSupport.expectEqual(hw.events, ["request", "stop", "cancel", "release"])
        TestSupport.expect(!session.isReleasing, "The switch that was still under way is checked before quitting")
    }

    /// Music still plays when Quill quits, so the release has to wait for the
    /// next launch.
    private static func testNextLaunchGivesBackWhatQuittingCouldNot() {
        let hw = Hardware()
        let saved = Saved()
        hw.ready = true
        let first = BluetoothMicSession(hardware: hw, memory: saved.memory)
        for _ in 0..<3 { first.update(selection: "default", recording: false) }
        TestSupport.expectEqual(saved.output, headset.outputUID)
        hw.releaseSucceeds = false
        first.shutdown(quitting: true)
        TestSupport.expectEqual(saved.output, headset.outputUID)

        hw.events = []
        let second = BluetoothMicSession(hardware: hw, memory: saved.memory)
        second.update(selection: nil, recording: false)
        TestSupport.expect(second.isReleasing, "It waits while the music plays")
        second.update(selection: nil, recording: true)
        hw.releaseSucceeds = true
        second.update(selection: nil, recording: false)
        TestSupport.expectEqual(hw.events, ["release", "release"])
        TestSupport.expect(!second.isReleasing, "Given back once it can be")
        TestSupport.expectEqual(saved.output, nil)

        // Back to normal by itself meanwhile: nothing is written to it.
        hw.events = []
        hw.isSwitched = false
        saved.output = headset.outputUID
        let third = BluetoothMicSession(hardware: hw, memory: saved.memory)
        third.update(selection: nil, recording: false)
        TestSupport.expectEqual(hw.events, [])
        TestSupport.expectEqual(saved.output, nil)
    }

    private static func testOffGivesBackAnEarlierRunsHeadset() {
        let hw = LiveHardware()
        let saved = Saved()
        saved.output = headset.outputUID
        let warmup = BluetoothMicWarmup(hardware: hw, memory: saved.memory, isAuthorized: { true })
        warmup.update(selection: nil, recording: false)
        waitFor(hw.releasing, "Given back though the setting is off")
    }

    private static func testSuspendReleases() {
        let hw = LiveHardware()
        let warmup = BluetoothMicWarmup(hardware: hw, isAuthorized: { true })
        warmup.update(selection: "default", recording: false)
        waitFor(hw.started, "The microphone is kept ready")
        let done = DispatchSemaphore(value: 0)
        warmup.suspend { done.signal() }
        waitFor(done, "Quitting gives the headset back")
        TestSupport.expectEqual(hw.log.filter { $0 != "route" }, ["request", "start", "stop", "release"])

        let denied = LiveHardware()
        let blocked = BluetoothMicWarmup(hardware: denied, isAuthorized: { false })
        let asked = DispatchSemaphore(value: 0)
        let watch = blocked.status.sink { if $0 == .needsPermission { asked.signal() } }
        blocked.update(selection: "default", recording: false)
        waitFor(asked, "Say that microphone access is needed")
        TestSupport.expectEqual(denied.log, [])
        watch.cancel()
    }
}

private enum TestSupport {
    static func expect(_ condition: Bool, _ message: String) { precondition(condition, message) }
    static func expectEqual<T: Equatable>(_ actual: T, _ expected: T) {
        precondition(actual == expected, "\(actual) is not \(expected)")
    }
}
