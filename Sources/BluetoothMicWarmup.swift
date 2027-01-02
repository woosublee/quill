import AppKit
import AVFoundation
import Combine
import os

/// The headset Quill switched and hasn't given back. Quitting while music plays
/// can't wait for it to end, so the next launch gives it back.
struct BluetoothMicMemory {
    var load: () -> String?
    var save: (String?) -> Void

    static let none = BluetoothMicMemory(load: { nil }, save: { _ in })
    static let saved = BluetoothMicMemory(
        load: { UserDefaults.standard.string(forKey: "switched_bluetooth_output") },
        save: { UserDefaults.standard.set($0, forKey: "switched_bluetooth_output") }
    )
}

/// Keeps a supported headset's microphone ready between recordings (#1000).
/// All HAL operations are serialized off the recording path. Route changes,
/// permission revocations and Bluetooth handoffs can happen without an
/// AVCaptureDevice disconnect, so recheck while enabled, even between sessions.
final class BluetoothMicWarmup: @unchecked Sendable {
    static let preferenceKey = "keep_bluetooth_mic_ready"
    /// How long a recording's start may wait for a Bluetooth call in progress.
    private static let intentWait: DispatchTimeInterval = .milliseconds(250)

    let status = CurrentValueSubject<BluetoothMicSession.Status, Never>(.inactive)
    private let queue = DispatchQueue(label: "com.woosublee.quill.bluetooth-warmup", qos: .userInitiated)
    private let session: BluetoothMicSession
    private let isAuthorized: () -> Bool
    private var timer: DispatchSourceTimer?
    private var selection: String?
    private var recording = false
    private var suspended = false
    private var workspaceObservers: [NSObjectProtocol] = []
    /// Whether the queue has a Bluetooth route to look after, and the updates
    /// it hasn't seen yet, any of which may give it one.
    private let engagement = OSAllocatedUnfairLock(initialState: (isEngaged: false, pending: 0))

    init(
        hardware: BluetoothMicHardware = CoreAudioBluetoothMic(),
        memory: BluetoothMicMemory = .none,
        isAuthorized: @escaping () -> Bool = {
            AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    ) {
        session = BluetoothMicSession(hardware: hardware, memory: memory)
        if memory.load() != nil { engagement.withLock { $0.isEngaged = true } }
        self.isAuthorized = isAuthorized
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) {
                [weak self] _ in
                // The Mac sleeps once this returns, so give the headset back first.
                let released = DispatchSemaphore(value: 0)
                self?.suspend { released.signal() }
                if self != nil { _ = released.wait(timeout: .now() + 1) }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) {
                [weak self] _ in self?.resume()
            },
        ]
    }

    deinit {
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    /// `selection` is the microphone to keep ready, or nil for none.
    func update(selection: String?, recording: Bool) {
        // Off and nothing to give back: never touch Bluetooth.
        let isNeeded = engagement.withLock { state in
            guard selection != nil || state.isEngaged || state.pending > 0 else { return false }
            state.pending += 1
            return true
        }
        guard isNeeded else { return }
        let seen = DispatchSemaphore(value: 0)
        queue.async {
            self.selection = selection
            self.recording = recording
            self.engagement.withLock { state in
                state.pending -= 1
                if selection != nil { state.isEngaged = true }
            }
            seen.signal()
            self.refresh()
        }
        // A recording must not start while a release is being written, so let
        // the queue see it first. A Bluetooth driver that doesn't answer must
        // not hold the recording up either.
        if recording { _ = seen.wait(timeout: .now() + Self.intentWait) }
    }

    private func refresh() {
        guard !suspended else { return }
        let authorized = selection != nil && isAuthorized()
        let delay = session.update(selection: authorized ? selection : nil, recording: recording)
        let current = selection != nil && !authorized ? .needsPermission : session.status
        status.send(session.isReleasing ? .releasing : current)
        guard selection != nil || session.isReleasing else {
            timer?.cancel()
            timer = nil
            engagement.withLock { $0.isEngaged = false }
            return
        }
        if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.refresh() }
            timer.resume()
            self.timer = timer
        }
        timer?.schedule(deadline: .now() + delay, leeway: .milliseconds(30))
    }

    /// Sleep and quitting can't rely on a later timer tick. Gives the headset
    /// back, then calls `completion` on the warmup queue.
    func suspend(quitting: Bool = false, completion: @escaping @Sendable () -> Void) {
        queue.async {
            self.suspended = true
            self.timer?.cancel()
            self.timer = nil
            self.session.shutdown(quitting: quitting)
            self.status.send(self.session.isReleasing ? .releasing : .inactive)
            completion()
        }
    }

    private func resume() {
        queue.async {
            self.suspended = false
            self.refresh()
        }
    }
}

/// The only route we may restore is one we successfully switched ourselves.
/// Time is injected so tests can cover asynchronous profile changes without audio.
final class BluetoothMicSession {
    enum Status: Equatable {
        case inactive, needsPermission, unavailable, busy, preparing, ready, failed, releasing
    }

    private(set) var status: Status = .inactive
    private let hardware: BluetoothMicHardware
    private let memory: BluetoothMicMemory
    /// An earlier run's headset is looked for once.
    private var hasLookedBack = false
    private var owned: BluetoothMicRoute? {
        didSet { if owned != oldValue { memory.save(owned?.outputUID) } }
    }
    private var pending: BluetoothMicRoute?
    private var deadline: ContinuousClock.Instant?
    private var verifyReleaseAfter: ContinuousClock.Instant?
    private var retryAfter: ContinuousClock.Instant?
    private(set) var isReleasing = false

    init(hardware: BluetoothMicHardware, memory: BluetoothMicMemory = .none) {
        self.hardware = hardware
        self.memory = memory
    }

    /// Takes back what an earlier run switched, to release it like our own.
    private func lookBack() {
        guard !hasLookedBack else { return }
        hasLookedBack = true
        guard let outputUID = memory.load() else { return }
        if let route = hardware.switchedRoute(outputUID: outputUID) {
            owned = route
            isReleasing = true
        } else {
            // Gone, or back to normal by itself.
            memory.save(nil)
        }
    }

    @discardableResult
    func update(selection: String?, recording: Bool, now: ContinuousClock.Instant = .now) -> TimeInterval {
        lookBack()
        if selection == nil {
            retryAfter = nil
            status = .inactive
        }
        // Recording is marked active before AVFoundation starts the device.
        if isReleasing { return recording ? 2 : finishRelease(now: now) }
        let route = selection.flatMap { hardware.route(for: $0) }
        if let owned {
            guard owned == route else {
                status = .inactive
                return beginRelease()
            }
            // Never renegotiate the profile underneath a live recording.
            if recording { return 2 }
            if let deadline {
                if hardware.stereoReady(owned) {
                    // The HAL can still be draining after stopRunning returns.
                    guard hardware.inputIsIdle(owned) else {
                        status = .busy
                        return 0.2
                    }
                    self.deadline = nil
                    if hardware.startIdleInput(owned) {
                        status = .ready
                        return 2
                    }
                } else if now < deadline {
                    return 0.1
                }
            } else if hardware.stereoReady(owned) {
                return 2
            }
            // A failed handoff or downgrade must not repeatedly interrupt playback.
            status = .failed
            retryAfter = now.advanced(by: .seconds(30))
            return beginRelease()
        }

        guard let route else {
            pending = nil
            status = selection == nil ? .inactive : .unavailable
            return 2
        }
        if let retryAfter, now < retryAfter { return 2 }
        guard !recording, hardware.canBegin(route) else {
            status = .busy
            pending = nil
            return 2
        }
        // Confirm the same idle route twice before switching. The output may
        // still be negotiating its initial Bluetooth connection.
        status = .preparing
        guard pending == route else {
            pending = route
            return 0.2
        }
        pending = nil
        guard hardware.requestStereo(route) else {
            status = .failed
            retryAfter = now.advanced(by: .seconds(30))
            return 2
        }
        owned = route
        deadline = now.advanced(by: .seconds(2))
        return 0.1
    }

    private func beginRelease() -> TimeInterval {
        hardware.stopIdleInput()
        isReleasing = true
        // The HAL can ignore a profile reset until the input has drained.
        return 0.1
    }

    private func finishRelease(now: ContinuousClock.Instant = .now) -> TimeInterval {
        if let verifyReleaseAfter, now < verifyReleaseAfter { return 0.2 }
        guard let owned, hardware.releaseStereo(owned, cancelPending: deadline != nil) else { return 2 }
        // A reset can be accepted while the original request is still in flight.
        // Keep ownership until the negotiation window closes, then verify again.
        verifyReleaseAfter = deadline
        deadline = nil
        if let verifyReleaseAfter, now < verifyReleaseAfter { return 0.2 }
        verifyReleaseAfter = nil
        self.owned = nil
        isReleasing = false
        return 0.5
    }

    /// Waking can finish what sleep left; after quitting nothing can, so a
    /// switch still being negotiated is waited for and checked again.
    func shutdown(quitting: Bool = false) {
        pending = nil
        status = .inactive
        guard owned != nil else { return }
        if !isReleasing { _ = beginRelease() }
        // Bound the delay. A busy route stays pending on wake. Never force a
        // reset over another client just to finish quitting.
        var limit = ContinuousClock.now.advanced(by: .milliseconds(quitting ? 1000 : 300))
        if quitting, let negotiationEnd = verifyReleaseAfter ?? deadline {
            limit = max(limit, negotiationEnd.advanced(by: .milliseconds(300)))
        }
        repeat {
            Thread.sleep(forTimeInterval: 0.1)
            _ = finishRelease()
        } while isReleasing && .now < limit
    }
}
