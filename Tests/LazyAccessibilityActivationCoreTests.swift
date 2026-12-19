import Foundation
import os

@main
struct LazyAccessibilityActivationCoreTests {
    static func main() {
        testChromiumBrowserMatching()
        testChromiumBrowserGetsBothAttributesInOrder()
        testElectronAppGetsOnlyManualAccessibility()
        testVSCodeRetry()
        testNativeAppIsNeverWritten()
        testFailedWriteDoesNotSkipLaterAttribute()
        testActivationIsReappliedEachTime()
        testElectronBundleDetection()
        testStaleWorkNeverWrites()
        testRecheckBetweenWrites()
        testOnlyWhatQuillTurnedOnIsRestored()
        print("LazyAccessibilityActivationCoreTests passed")
    }

    private static let core = LazyAccessibilityActivationCore.self

    private static func testChromiumBrowserMatching() {
        for bundleIdentifier in [
            "com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac.Beta",
            "com.brave.Browser", "company.thebrowser.Browser", "org.chromium.Chromium"
        ] {
            TestSupport.expect(core.isChromiumBrowser(bundleIdentifier: bundleIdentifier),
                               "Known Chromium browsers and their channels should be recognized")
        }
        for bundleIdentifier in [
            nil, "", "com.google.ChromeRemoteDesktop", "com.apple.Safari",
            "com.microsoft.VSCode", "com.example.chrome", "org.mozilla.firefox"
        ] as [String?] {
            TestSupport.expect(!core.isChromiumBrowser(bundleIdentifier: bundleIdentifier),
                               "Window-manager-sensitive flag must stay limited to known browsers")
        }
    }

    private static func testChromiumBrowserGetsBothAttributesInOrder() {
        var electronChecks = 0
        var writes: [String] = []
        let result = core.activate(
            bundleIdentifier: "com.google.Chrome",
            isElectronApp: { electronChecks += 1; return false },
            setTrue: { writes.append($0); return true }
        )
        TestSupport.expectEqual(writes, ["AXManualAccessibility", "AXEnhancedUserInterface"])
        TestSupport.expectEqual(result.map(\.succeeded), [true, true])
        TestSupport.expectEqual(electronChecks, 0)
    }

    private static func testElectronAppGetsOnlyManualAccessibility() {
        var writes: [String] = []
        core.activate(
            bundleIdentifier: "com.example.synthetic-editor",
            isElectronApp: { true },
            setTrue: { writes.append($0); return true }
        )
        TestSupport.expectEqual(writes, ["AXManualAccessibility"])
    }

    private static func testVSCodeRetry() {
        for cancel in [false, true] {
            let request = LazyAccessibilityRequest()
            let writes = OSAllocatedUnfairLock(initialState: [String]())
            var retry: (@Sendable () -> Void)?
            core.prepare(
                bundleIdentifier: "com.microsoft.VSCode",
                activate: {
                    core.activate(
                        bundleIdentifier: "com.microsoft.VSCode",
                        isElectronApp: { true },
                        canWrite: { request.allowsWrite(isTrusted: true, isCurrentTarget: true) },
                        setTrue: { attribute in
                            writes.withLock { $0.append(attribute) }
                            return true
                        }
                    )
                },
                schedule: { delay, work in
                    TestSupport.expectEqual(delay, 2.5)
                    TestSupport.expect(retry == nil, "Only one retry should be scheduled")
                    retry = work
                }
            )
            TestSupport.expectEqual(writes.withLock { $0 }, ["AXManualAccessibility"])
            TestSupport.expect(retry != nil, "VS Code needs a delayed opt-in even after a successful write")
            if cancel { request.cancel() }
            retry?()
            let expected = Array(repeating: "AXManualAccessibility", count: cancel ? 1 : 2)
            TestSupport.expectEqual(writes.withLock { $0 }, expected)
        }

        for bundle in ["com.google.Chrome", "com.microsoft.VSCodeOther", "com.example.editor", nil] {
            core.prepare(bundleIdentifier: bundle, activate: {}, schedule: { _, _ in
                fatalError("Only VS Code should receive a delayed retry")
            })
        }
    }

    private static func testNativeAppIsNeverWritten() {
        for bundleIdentifier in ["com.apple.TextEdit", nil] as [String?] {
            var writes: [String] = []
            let result = core.activate(
                bundleIdentifier: bundleIdentifier,
                isElectronApp: { false },
                setTrue: { writes.append($0); return true }
            )
            TestSupport.expect(writes.isEmpty && result.isEmpty,
                               "Native apps must not receive Chromium/Electron opt-in attributes")
        }
    }

    private static func testFailedWriteDoesNotSkipLaterAttribute() {
        var writes: [String] = []
        let result = core.activate(
            bundleIdentifier: "com.brave.Browser",
            isElectronApp: { false },
            setTrue: { attribute in
                writes.append(attribute)
                return attribute != "AXManualAccessibility"
            }
        )
        TestSupport.expectEqual(writes, ["AXManualAccessibility", "AXEnhancedUserInterface"])
        TestSupport.expectEqual(result.map(\.succeeded), [false, true])
    }

    private static func testActivationIsReappliedEachTime() {
        // A reused process ID or a tree the browser later disabled must not be skipped by a cache.
        var writes = 0
        for _ in 0..<3 {
            core.activate(
                bundleIdentifier: "com.google.Chrome",
                isElectronApp: { false },
                setTrue: { _ in writes += 1; return true }
            )
        }
        TestSupport.expectEqual(writes, 6)
    }

    private static func testStaleWorkNeverWrites() {
        let request = LazyAccessibilityRequest()
        TestSupport.expect(!request.allowsWrite(isTrusted: false, isCurrentTarget: true), "Permission lost")
        TestSupport.expect(!request.allowsWrite(isTrusted: true, isCurrentTarget: false), "App switched or relaunched")

        // Hold the queue until Edit Mode or monitoring stops, then drain the stale work.
        let queue = DispatchQueue(label: "test.staleAX")
        queue.suspend()
        queue.async {
            core.activate(
                bundleIdentifier: "com.google.Chrome",
                isElectronApp: { false },
                canWrite: { request.allowsWrite(isTrusted: true, isCurrentTarget: true) },
                setTrue: { _ in fatalError("Cancelled request attempted a write") }
            )
        }
        request.cancel()
        queue.resume()
        queue.sync {}
    }

    private static func testOnlyWhatQuillTurnedOnIsRestored() {
        var record = LazyAccessibilityRecord<String>()
        record.turnedOn("AXManualAccessibility", in: "editor", wasOnBefore: false)
        // On the next activation it is on because Quill turned it on.
        record.turnedOn("AXManualAccessibility", in: "editor", wasOnBefore: true)
        record.turnedOn("AXManualAccessibility", in: "editor", wasOnBefore: false)
        // Another assistive app had already turned this one on.
        record.turnedOn("AXEnhancedUserInterface", in: "editor", wasOnBefore: true)
        record.turnedOn("AXEnhancedUserInterface", in: "browser", wasOnBefore: false)
        record.turnedOn("AXManualAccessibility", in: "quit", wasOnBefore: false)

        // An app that quit is dropped unwritten; one that didn't answer stays.
        var tried: [String] = []
        record.restore(isRunning: { $0 != "quit" }) { attribute, app in
            tried.append("\(app) \(attribute)")
            return app != "browser"
        }
        TestSupport.expectEqual(tried, ["editor AXManualAccessibility", "browser AXEnhancedUserInterface"])
        TestSupport.expectEqual(record.entries.map(\.app), ["browser"])
        record.restore(isRunning: { _ in true }) { _, _ in true }
        TestSupport.expect(record.entries.isEmpty, "Nothing is left once everything was turned off")
    }

    private static func testRecheckBetweenWrites() {
        let request = LazyAccessibilityRequest()
        let result = core.activate(
            bundleIdentifier: "com.google.Chrome",
            isElectronApp: { false },
            canWrite: { request.allowsWrite(isTrusted: true, isCurrentTarget: true) },
            setTrue: { _ in request.cancel(); return true }
        )
        TestSupport.expectEqual(result.map(\.attribute), ["AXManualAccessibility"])
    }

    private static func testElectronBundleDetection() {
        let bundle = URL(fileURLWithPath: "/Applications/Synthetic Editor.app", isDirectory: true)
        var checkedPaths: [String] = []
        let detected = core.isElectronBundle(at: bundle) { path in
            checkedPaths.append(path)
            return true
        }
        TestSupport.expect(detected, "Bundles containing the Electron framework should be detected")
        TestSupport.expectEqual(
            checkedPaths,
            ["/Applications/Synthetic Editor.app/Contents/Frameworks/Electron Framework.framework"]
        )
        TestSupport.expect(!core.isElectronBundle(at: bundle) { _ in false },
                           "Bundles without the framework are not Electron")
        TestSupport.expect(!core.isElectronBundle(at: nil) { _ in true },
                           "Processes without a bundle are not Electron")
    }
}

private enum TestSupport {
    static func expect(_ condition: Bool, _ message: String) { precondition(condition, message) }
    static func expectEqual<T: Equatable>(_ actual: T, _ expected: T) {
        precondition(actual == expected, "\(actual) is not \(expected)")
    }
}
