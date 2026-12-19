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

    /// VS Code can acknowledge the first opt-in but still expose an empty selection.
    /// A second request after the editor has initialized lets subsequent selections through.
    static func prepare(
        bundleIdentifier: String?,
        activate: @escaping @Sendable () -> Void,
        schedule: (TimeInterval, @escaping @Sendable () -> Void) -> Void
    ) {
        activate()
        if bundleIdentifier == "com.microsoft.VSCode" {
            schedule(2.5, activate)
        }
    }

    static func isElectronBundle(at bundleURL: URL?, fileExists: (String) -> Bool) -> Bool {
        guard let bundleURL else { return false }
        let framework = bundleURL
            .appendingPathComponent("Contents/Frameworks/Electron Framework.framework", isDirectory: true)
        return fileExists(framework.path)
    }
}

/// The attributes Quill turned on in other apps, to turn off again when Edit
/// Mode is turned off or Quill quits. One that was on already, for another
/// assistive app, isn't Quill's to turn off.
struct LazyAccessibilityRecord: Sendable {
    private(set) var attributes: [pid_t: [String]] = [:]

    mutating func turnedOn(_ attribute: String, for processIdentifier: pid_t, wasOnBefore: Bool) {
        guard !wasOnBefore, attributes[processIdentifier]?.contains(attribute) != true else { return }
        attributes[processIdentifier, default: []].append(attribute)
    }

    mutating func takeAll() -> [pid_t: [String]] {
        defer { attributes = [:] }
        return attributes
    }
}

enum LazyAccessibilityActivation {
    private static let record = OSAllocatedUnfairLock(initialState: LazyAccessibilityRecord())

    /// Turns off what Quill turned on. VoiceOver needs the same trees, so
    /// nothing changes while it runs.
    static func restore(on queue: DispatchQueue, waitingUpTo timeout: TimeInterval = 0) {
        guard record.withLock({ !$0.attributes.isEmpty }) else { return }
        let keepsTrees = NSWorkspace.shared.isVoiceOverEnabled
        let done = DispatchSemaphore(value: 0)
        queue.async {
            defer { done.signal() }
            let changed = record.withLock { $0.takeAll() }
            guard !keepsTrees, AXIsProcessTrusted() else { return }
            for (processIdentifier, attributes) in changed {
                let appElement = AXUIElementCreateApplication(processIdentifier)
                AXUIElementSetMessagingTimeout(appElement, 0.3)
                for attribute in attributes {
                    AXUIElementSetAttributeValue(appElement, attribute as CFString, kCFBooleanFalse)
                }
            }
        }
        if timeout > 0 { _ = done.wait(timeout: .now() + timeout) }
    }

    private static func isOn(_ attribute: String, in appElement: AXUIElement) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, attribute as CFString, &value) == .success else { return false }
        return (value as? Bool) == true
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

    /// Check trust, focus and cancellation again on every attempt, including the delayed one.
    private static func activate(app: NSRunningApplication, processIdentifier: pid_t, request: LazyAccessibilityRequest) {
        func canWrite() -> Bool {
            // Compare running applications, not just PIDs or bundle IDs, across relaunches.
            request.allowsWrite(
                isTrusted: AXIsProcessTrusted(),
                isCurrentTarget: app.isActive && !app.isTerminated
                    && NSRunningApplication(processIdentifier: processIdentifier) == app
            )
        }
        guard canWrite() else { return }
        let appElement = AXUIElementCreateApplication(processIdentifier)
        LazyAccessibilityActivationCore.activate(
            bundleIdentifier: app.bundleIdentifier,
            isElectronApp: {
                LazyAccessibilityActivationCore.isElectronBundle(at: app.bundleURL) {
                    FileManager.default.fileExists(atPath: $0)
                }
            },
            canWrite: canWrite,
            setTrue: { attribute in
                let wasOn = isOn(attribute, in: appElement)
                let result = AXUIElementSetAttributeValue(appElement, attribute as CFString, kCFBooleanTrue)
                // Recorded whatever the result: Chrome and Edge answer "not
                // implemented" and turn it on all the same.
                record.withLock { $0.turnedOn(attribute, for: processIdentifier, wasOnBefore: wasOn) }
                return result == .success
            }
        )
    }
}
