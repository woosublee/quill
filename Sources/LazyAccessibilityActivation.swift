import AppKit
import ApplicationServices
import Foundation
import os

/// Invalidated on the main thread. Never hold the lock across an AX call.
final class LazyAccessibilityRequest: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    func cancel() { cancelled.withLock { $0 = true } }

    func allowsWrite(isTrusted: Bool, isCurrentTarget: Bool) -> Bool {
        isTrusted && isCurrentTarget && !cancelled.withLock { $0 }
    }
}

/// Chromium and Electron build their accessibility trees only after a client opts in. Until then,
/// AXSelectedText reads fail and Edit Mode falls back to dictation (issue #237).
enum LazyAccessibilityActivationCore {
    static let electronAttribute = "AXManualAccessibility"
    static let chromiumBrowserAttribute = "AXEnhancedUserInterface"

    /// AXEnhancedUserInterface can disturb window managers, so it is limited to these browsers.
    /// Each entry also matches its channel variants, such as `com.google.Chrome.canary`.
    static let chromiumBrowserBundleIdentifiers = [
        "com.google.Chrome",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "com.vivaldi.Vivaldi",
        "org.chromium.Chromium",
        "company.thebrowser.Browser",
        "com.operasoftware.Opera"
    ]

    static func isChromiumBrowser(bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return chromiumBrowserBundleIdentifiers.contains { known in
            bundleIdentifier == known || bundleIdentifier.hasPrefix(known + ".")
        }
    }

    /// Returns the opt-in attributes to set, in order. `isElectronApp` is consulted only when needed.
    static func attributes(bundleIdentifier: String?, isElectronApp: () -> Bool) -> [String] {
        if isChromiumBrowser(bundleIdentifier: bundleIdentifier) {
            return [electronAttribute, chromiumBrowserAttribute]
        }
        return isElectronApp() ? [electronAttribute] : []
    }

    /// Sets each attribute independently so one failure cannot skip the other. Nothing is cached:
    /// re-applying on each activation is idempotent and avoids trusting a reused process ID.
    @discardableResult
    static func activate(
        bundleIdentifier: String?,
        isElectronApp: () -> Bool,
        canWrite: () -> Bool = { true },
        setTrue: (String) -> Bool
    ) -> [(attribute: String, succeeded: Bool)] {
        var results: [(attribute: String, succeeded: Bool)] = []
        for attribute in attributes(bundleIdentifier: bundleIdentifier, isElectronApp: isElectronApp) {
            guard canWrite() else { break }
            results.append((attribute, setTrue(attribute)))
        }
        return results
    }

    /// An app that is still launching doesn't answer, so it is asked again a
    /// few times. VS Code can acknowledge the first request but still expose an
    /// empty selection, so it gets a second one once its editor has started.
    static func prepare(
        bundleIdentifier: String?,
        activate: @escaping @Sendable () -> Bool,
        schedule: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    ) {
        @Sendable func attempt(retriesLeft: Int, asksAgain: Bool) {
            if activate() {
                guard asksAgain else { return }
                schedule(retryDelay) { attempt(retriesLeft: retriesLeft, asksAgain: false) }
            } else if retriesLeft > 0 {
                schedule(retryDelay) { attempt(retriesLeft: retriesLeft - 1, asksAgain: asksAgain) }
            }
        }
        attempt(retriesLeft: 3, asksAgain: bundleIdentifier == "com.microsoft.VSCode")
    }

    static let retryDelay: TimeInterval = 2.5

    static func isElectronBundle(at bundleURL: URL?, fileExists: (String) -> Bool) -> Bool {
        guard let bundleURL else { return false }
        let framework = bundleURL
            .appendingPathComponent("Contents/Frameworks/Electron Framework.framework", isDirectory: true)
        return fileExists(framework.path)
    }
}

/// The attributes Quill turned on in other apps, to turn off again when Edit
/// Mode is turned off or Quill quits. One that was on already, for another
/// assistive app, isn't Quill's to turn off. (Electron doesn't tell whether
/// its attribute is on, so there it counts as off.)
struct LazyAccessibilityRecord<App: Equatable> {
    private(set) var entries: [(app: App, attributes: [String])] = []

    mutating func turnedOn(_ attribute: String, in app: App, wasOnBefore: Bool) {
        guard !wasOnBefore else { return }
        guard let index = entries.firstIndex(where: { $0.app == app }) else {
            entries.append((app, [attribute]))
            return
        }
        if !entries[index].attributes.contains(attribute) { entries[index].attributes.append(attribute) }
    }

    /// Tries each one; what `turnOff` can't turn off stays, for the next time.
    mutating func restore(isRunning: (App) -> Bool, turnOff: (String, App) -> Bool) {
        entries = entries.compactMap { entry in
            guard isRunning(entry.app) else { return nil }
            let left = entry.attributes.filter { !turnOff($0, entry.app) }
            return left.isEmpty ? nil : (entry.app, left)
        }
    }
}

enum LazyAccessibilityActivation {
    /// Only touched on the queue the requests run on.
    nonisolated(unsafe) private static var record = LazyAccessibilityRecord<NSRunningApplication>()
    private static let messagingTimeout: Float = 0.5

    /// Turns off what Quill turned on, after any request already running on
    /// the queue. VoiceOver needs the same trees, so nothing changes while it
    /// runs, and it's tried again the next time.
    static func restore(on queue: DispatchQueue, completion: (@Sendable () -> Void)? = nil) {
        queue.async {
            defer { completion?() }
            guard !record.entries.isEmpty, !NSWorkspace.shared.isVoiceOverEnabled, AXIsProcessTrusted() else { return }
            record.restore(isRunning: isSameRunningApp) { attribute, app in
                let appElement = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
                let result = AXUIElementSetAttributeValue(appElement, attribute as CFString, kCFBooleanFalse)
                return result != .cannotComplete && result != .apiDisabled
            }
        }
    }

    /// Compares running applications, not just process IDs, which are reused.
    private static func isSameRunningApp(_ app: NSRunningApplication) -> Bool {
        !app.isTerminated && NSRunningApplication(processIdentifier: app.processIdentifier) == app
    }

    /// Nil when the app didn't answer in time.
    private static func isOn(_ attribute: String, in appElement: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(appElement, attribute as CFString, &value) {
        case .success: return (value as? Bool) == true
        case .cannotComplete: return nil
        default: return false
        }
    }

    static func prepare(
        app: NSRunningApplication, processIdentifier: pid_t, request: LazyAccessibilityRequest, queue: DispatchQueue
    ) {
        queue.async {
            LazyAccessibilityActivationCore.prepare(
                bundleIdentifier: app.bundleIdentifier,
                activate: { activate(app: app, processIdentifier: processIdentifier, request: request) },
                schedule: { delay, work in queue.asyncAfter(deadline: .now() + delay, execute: work) }
            )
        }
    }

    /// Check trust, focus and cancellation again on every attempt, including
    /// the delayed ones. False when the app didn't answer.
    private static func activate(app: NSRunningApplication, processIdentifier: pid_t, request: LazyAccessibilityRequest) -> Bool {
        func canWrite() -> Bool {
            request.allowsWrite(
                isTrusted: AXIsProcessTrusted(),
                isCurrentTarget: app.isActive && isSameRunningApp(app)
            )
        }
        guard canWrite() else { return true }
        var answered = true
        let appElement = AXUIElementCreateApplication(processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, messagingTimeout)
        LazyAccessibilityActivationCore.activate(
            bundleIdentifier: app.bundleIdentifier,
            isElectronApp: {
                LazyAccessibilityActivationCore.isElectronBundle(at: app.bundleURL) {
                    FileManager.default.fileExists(atPath: $0)
                }
            },
            canWrite: canWrite,
            setTrue: { attribute in
                // A busy app is left alone for now: whose setting it was
                // couldn't be told when restoring it.
                guard let wasOn = isOn(attribute, in: appElement) else {
                    answered = false
                    return false
                }
                // Reading can take a moment, in which the app may have changed.
                guard canWrite() else { return false }
                let result = AXUIElementSetAttributeValue(appElement, attribute as CFString, kCFBooleanTrue)
                // Recorded whatever the result: Chrome and Edge answer "not
                // implemented" and turn it on all the same.
                record.turnedOn(attribute, in: app, wasOnBefore: wasOn)
                return result == .success
            }
        )
        return answered
    }
}
