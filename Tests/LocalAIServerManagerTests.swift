import CryptoKit
import Foundation
import QuillProviderCore

@main
struct LocalAIServerManagerTests {
    static func main() async throws {
        try await testReplacingFilesOnlyHoldsThatModel()
        try await testReplacingFilesWaitsForMaintenance()
        try await testFinishingReplacementRestartsIdleServer()
        try await testBlockingReplacementRunsAndRethrows()
        try testDefaultHealthPollAllowsFirstLaunchShaderCompilation()
        try await testProcessExitDuringHealthPollFailsStartupImmediately()
        try await testLazyStartForwardsPrimaryShardAndModelContextWindow()
        try await testQualityModelLaunchesWithDeclared16KContext()
        try await testMissingContextWindowFallsBackTo8K()
        try await testMalformedReadinessResponseTerminatesProcessWithoutPublishingRunning()
        try await testEmptyReadinessContentTerminatesProcessWithoutPublishingRunning()
        try await testReasoningOnlyReadinessReplyPublishesRunning()
        try await testReasoningOnlyReadinessReplyFailsForChatModel()
        try await testBlankReasoningReadinessReplyFails()
        try await testIncompletePackageRefusesLaunch()
        try await testCorruptPackageRefusesLaunch()
        try await testRuntimeValidationRecoversInterruptedReplacementBeforeLaunch()
        try await testDefaultHealthPollUsesExplicitShortRequestTimeout()
        try await testHealthPollCannotExceedOverallDeadline()
        try await testHealthPollCancellationExitsPromptly()
        try await testReadinessPollRetriesUntilCompletionResponseSucceeds()
        try await testReadinessPollCannotExceedOverallDeadline()
        try await testReadinessPollCancellationExitsPromptly()
        try await testReadinessRetryPublishesRunningAfterCompletionSucceeds()
        try await testSecondRequestForSameModelReusesRunningProcess()
        try await testConcurrentSameModelRequestsCoalesceOneStartup()
        try await testCancellingOneOfTwoSameModelWaitersKeepsSharedStartup()
        try await testCancellingSoleStartupWaiterCleansProcessAndThrowsCancellation()
        try await testDifferentModelDuringStartupLetsEveryWaitingRequestFinishFirst()
        try await testCancellingSwitchWaitingOnStartupReturnsPromptly()
        try await testSwitchAfterPendingStartupWaitsForDelayedExit()
        try await testRequestForDifferentRunningModelWaitsForDelayedExitBeforeLaunchingSecond()
        try await testLateOldTerminationCallbackDoesNotClearNewSameModelLaunch()
        try await testHealthSuccessAfterProcessExitThrowsAndDoesNotPublishProcess()
        try await testUnhealthyStartupTerminatesProcess()
        try await testCrashedProcessRestartsOnNextRequest()
        try await testStopTerminatesRunningProcess()
        try await testStopForceTerminatesAfterGraceTimeout()
        try await testStopDuringStartupWaitsForDelayedExitCleanup()
        try await testMaintenanceWaitsForActiveRequestAndRejectsNewStartup()
        try await testMaintenanceCancelsStartupAndBlocksReplacement()
        try await testIdleShutdownTerminatesAfterTimeout()
        try await testIdleShutdownDoesNothingBeforeTimeout()
        try await testIdleShutdownDoesNotCancelNewStartupUsingOldTimestamp()
        try await testSuccessfulStartupRefreshesIdleTimestampAfterHealthWait()
        try await testHeldOpenOperationBlocksDifferentModelLaunchUntilRelease()
        try await testCancellingPendingSwitchUnblocksSameModelOperations()
        try await testIdleShutdownDoesNotTerminateHeldOpenOperation()
        try await testThrownOperationReleasesLease()
        try await testCancelledOperationReleasesLease()
        try await testOperationErrorIsPreservedWhileProcessLives()
        try await testOperationErrorBecomesProcessExitedAfterCrash()
        try await testManagerDeinitTerminatesRunningProcess()
        print("LocalAIServerManagerTests passed")
    }

    private static func testLazyStartForwardsPrimaryShardAndModelContextWindow() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalAIModelStore(rootDirectory: root)
        let process = FakeProcess()
        let launch = LockedBox<[LaunchRecord]>([])
        let healthChecks = LockedBox(0)
        let manager = LocalAIServerManager(
            store: store,
            idleTimeout: 300,
            launchProcess: { model, modelURL, port, contextSize in
                launch.withValue { $0.append(LaunchRecord(modelID: model.id, modelURL: modelURL, port: port, contextSize: contextSize)) }
                return (process, port)
            },
            pollHealth: { _ in
                healthChecks.withValue { $0 += 1 }
                return true
            },
            readinessProbe: successfulReadinessProbe,
            validateModel: { _ in .ready },
            now: { Date(timeIntervalSince1970: 0) }
        )

        let baseURL = try await manager.withBaseURL(for: multiArtifactModel) { $0 }

        let records = launch.value
        try require(records.count == 1, "expected one launch")
        try require(records[0].modelURL == store.modelURL(for: multiArtifactModel), "manager must pass the store's primary-shard model URL")
        try require(records[0].contextSize == 16_384, "model capability context window was not forwarded exactly")
        try require(healthChecks.value == 1, "expected one health check")
        try require(baseURL.absoluteString.hasPrefix("http://127.0.0.1:"), "base URL must use loopback")
        try require(baseURL.absoluteString.hasSuffix("/v1"), "base URL must use the OpenAI-compatible /v1 path")
    }

    private static func testQualityModelLaunchesWithDeclared16KContext() async throws {
        let process = FakeProcess()
        let launch = LockedBox<[LaunchRecord]>([])
        let manager = makeManager(
            launchProcess: { model, modelURL, port, contextSize in
                launch.withValue {
                    $0.append(LaunchRecord(modelID: model.id, modelURL: modelURL, port: port, contextSize: contextSize))
                }
                return (process, port)
            }
        )

        _ = try await manager.withBaseURL(for: LocalAIModelCatalog.quality) { $0 }

        let records = launch.value
        try require(records.count == 1, "quality model should launch once")
        try require(records[0].contextSize == 16_384, "Quality Qwen launches with declared 16K context")
    }

    private static func testMissingContextWindowFallsBackTo8K() async throws {
        let process = FakeProcess()
        let launch = LockedBox<[LaunchRecord]>([])
        let model = LocalAIModel(
            id: "no-context-window",
            displayName: "No context window",
            description: "Test model",
            artifacts: [
                LocalAIModelArtifact(
                    downloadURL: URL(string: "https://example.com/no-context-window.gguf")!,
                    expectedFileName: "no-context-window.gguf",
                    approximateBytes: 16,
                    checksumSHA256: String(repeating: "0", count: 64)
                )
            ],
            approximateResidentRAMBytes: 32,
            capabilities: AIModelCapabilities(
                features: [.postProcessing],
                modalities: [.text],
                recommendedContextWindow: nil
            )
        )
        let manager = makeManager(
            launchProcess: { selectedModel, modelURL, port, contextSize in
                launch.withValue {
                    $0.append(LaunchRecord(modelID: selectedModel.id, modelURL: modelURL, port: port, contextSize: contextSize))
                }
                return (process, port)
            }
        )

        _ = try await manager.withBaseURL(for: model) { $0 }

        try require(launch.value[0].contextSize == 8_192, "models without a declared context use the 8K fallback")
    }

    private static func testMalformedReadinessResponseTerminatesProcessWithoutPublishingRunning() async throws {
        let process = FakeProcess()
        let observedRequests = LockedBox<[URLRequest]>([])
        let snapshots = LockedBox<[LocalAIServerManager.LifecycleSnapshot]>([])
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: { request in
                observedRequests.withValue { $0.append(request) }
                return (Data("not JSON".utf8), readinessResponse(for: request, statusCode: 200))
            },
            observeLifecycle: { snapshot in
                snapshots.withValue { $0.append(snapshot) }
            }
        )

        let result = await resultTask { try await manager.withBaseURL(for: testModel) { $0 } }.value

        try requireStartFailed(result, "malformed readiness output must fail startup")
        try require(process.terminateCallCount == 1, "malformed readiness output must terminate the child")
        try require(
            !snapshots.value.contains(where: { $0.phase == .running }),
            "malformed readiness output must not publish a running lifecycle snapshot"
        )
        try assertFixedSourceFreeReadinessRequest(observedRequests.value)
    }

    private static func testEmptyReadinessContentTerminatesProcessWithoutPublishingRunning() async throws {
        let process = FakeProcess()
        let snapshots = LockedBox<[LocalAIServerManager.LifecycleSnapshot]>([])
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: { request in
                let body = Data("{\"choices\":[{\"message\":{\"content\":\"\"}}]}".utf8)
                return (body, readinessResponse(for: request, statusCode: 200))
            },
            observeLifecycle: { snapshot in
                snapshots.withValue { $0.append(snapshot) }
            }
        )

        let result = await resultTask { try await manager.withBaseURL(for: testModel) { $0 } }.value

        try requireStartFailed(result, "empty readiness output must fail startup")
        try require(process.terminateCallCount == 1, "empty readiness output must terminate the child")
        try require(
            !snapshots.value.contains(where: { $0.phase == .running }),
            "empty readiness output must not publish a running lifecycle snapshot"
        )
    }

    // #922: Qwen3-ASR's re-uploaded GGUF reads its "language <Name>" prefix as
    // reasoning, so a text probe's answer arrives in reasoning_content with an
    // empty content. For a speech model that is an answer, so it's ready.
    private static func testReasoningOnlyReadinessReplyPublishesRunning() async throws {
        let process = FakeProcess()
        let snapshots = LockedBox<[LocalAIServerManager.LifecycleSnapshot]>([])
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: readinessReply(content: "", reasoning: "language None"),
            observeLifecycle: { snapshot in snapshots.withValue { $0.append(snapshot) } }
        )
        _ = try await manager.withBaseURL(for: speechModel) { $0 }
        try require(snapshots.value.contains(where: { $0.phase == .running }), "a speech model is published as running")
        try require(process.terminateCallCount == 0, "the server keeps running")
    }

    // Cleanup and summaries read only content, so a chat model answering only
    // in reasoning still fails at startup instead of failing every request.
    private static func testReasoningOnlyReadinessReplyFailsForChatModel() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: readinessReply(content: "", reasoning: "thinking")
        )
        let result = await resultTask { try await manager.withBaseURL(for: testModel) { $0 } }.value
        try requireStartFailed(result, "a chat model needs content")
        try require(process.terminateCallCount == 1, "the child is terminated")
    }

    private static func testBlankReasoningReadinessReplyFails() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: readinessReply(content: "", reasoning: "  \n")
        )
        let result = await resultTask { try await manager.withBaseURL(for: speechModel) { $0 } }.value
        try requireStartFailed(result, "blank reasoning is no answer")
        try require(process.terminateCallCount == 1, "the child is terminated")
    }

    private static func readinessReply(content: String, reasoning: String) -> LocalAIServerManager.ReadinessProbe {
        { request in
            let message: [String: Any] = ["role": "assistant", "content": content, "reasoning_content": reasoning]
            let body = try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": message]]])
            return (body, readinessResponse(for: request, statusCode: 200))
        }
    }

    private static func testIncompletePackageRefusesLaunch() async throws {
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (FakeProcess(), port)
            },
            validateModel: { _ in .partial(downloadedBytes: 16, expectedBytes: 32) }
        )

        let result = await resultTask {
            try await manager.withBaseURL(for: multiArtifactModel) { $0 }
        }.value

        try requireModelUnavailable(
            result,
            containing: multiArtifactModel.id,
            and: "16 of 32 bytes",
            message: "incomplete package should report a detailed unavailable error"
        )
        try require(launchCount.value == 0, "incomplete package must be rejected before process launch")
    }

    private static func testCorruptPackageRefusesLaunch() async throws {
        let launchCount = LockedBox(0)
        let corruptArtifact = multiArtifactModel.artifacts[1].expectedFileName
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (FakeProcess(), port)
            },
            validateModel: { _ in .corrupt("\(corruptArtifact): Model artifact checksum mismatch.") }
        )

        let result = await resultTask {
            try await manager.withBaseURL(for: multiArtifactModel) { $0 }
        }.value

        try requireModelCorrupt(
            result,
            containing: corruptArtifact,
            and: "checksum mismatch",
            message: "corrupt package should preserve artifact diagnostics"
        )
        try require(launchCount.value == 0, "corrupt package must be rejected before process launch")
    }

    private static func testRuntimeValidationRecoversInterruptedReplacementBeforeLaunch() async throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let contents = [Data(repeating: 41, count: 16), Data(repeating: 42, count: 20)]
        let model = validatedModel(id: "runtime-recovery", contents: contents)
        let store = LocalAIModelStore(rootDirectory: root)
        let token = UUID().uuidString
        try store.ensureModelsDirectoryExists()
        for (artifact, data) in zip(model.artifacts, contents) {
            try data.write(to: store.backupArtifactURL(for: artifact, token: token))
        }
        try Data([99]).write(to: store.artifactURL(for: model.artifacts[0]))
        let launchCount = LockedBox(0)
        let manager = LocalAIServerManager(
            store: store,
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (FakeProcess(), port)
            },
            pollHealth: { _ in true },
            readinessProbe: successfulReadinessProbe
        )

        _ = try await manager.withBaseURL(for: model) { $0 }

        try require(launchCount.value == 1, "runtime recovery should restore the package before launch")
        try require(store.installStatus(for: model) == .ready, "runtime recovery did not restore a ready package")
        for artifact in model.artifacts {
            try require(
                !directoryEntryExists(at: store.backupArtifactURL(for: artifact, token: token)),
                "runtime recovery left a stale transaction backup"
            )
        }
    }

    // With a 60 s health wait, a server that exits at launch must fail startup at
    // once instead of making the user wait for the whole health poll.
    private static func testProcessExitDuringHealthPollFailsStartupImmediately() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                    process.simulateCrash()
                }
                return (process, port)
            },
            pollHealth: { _ in
                // Simulates /health refusing connections for the whole wait.
                for _ in 0..<3_000 {
                    if Task.isCancelled { return false }
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
                return true
            }
        )
        let start = Date()
        do {
            _ = try await manager.withBaseURL(for: testModel) { $0 }
            try require(false, "startup must fail when the server exits during the health poll")
        } catch {
            try require(!(error is CancellationError), "startup failure is not reported as cancellation")
        }
        let elapsed = Date().timeIntervalSince(start)
        try require(elapsed < 3, "process exit ends the health poll early (took \(elapsed) s)")
    }

    // A newly installed llama-server compiles its Metal shaders on first launch,
    // which took about 16 s with llama.cpp b11046 on an M4 Max, then under 1 s.
    // #913: an update swaps one model's files. Only that model's requests wait
    // for the swap; another model keeps working, and nothing fails.
    private static func testReplacingFilesOnlyHoldsThatModel() async throws {
        let launches = LockedBox<[String]>([])
        let manager = makeManager(launchProcess: { model, _, port, _ in
            launches.withValue { $0.append(model.id) }
            return (FakeProcess(), port)
        })
        await manager.beginReplacingFiles(of: testModel)

        let held = Task { try await manager.withBaseURL(for: testModel) { $0 } }
        _ = try await manager.withBaseURL(for: otherModel) { $0 }
        for _ in 0..<50 { await Task.yield() }
        try require(launches.value == ["other-model"], "the model being replaced doesn't start mid-swap")

        await manager.finishReplacingFiles(of: testModel)
        _ = try await held.value
        try require(launches.value == ["other-model", "test-model"], "its request runs after the swap")
    }

    // A deletion's maintenance may be running; the swap waits for it instead of
    // failing and throwing away the finished download.
    private static func testReplacingFilesWaitsForMaintenance() async throws {
        let operationStarted = DispatchSemaphore(value: 0)
        let operationGate = AsyncGate()
        let manager = makeManager(launchProcess: { _, _, port, _ in (FakeProcess(), port) })
        let heldRequest = resultTask {
            try await manager.withBaseURL(for: otherModel) { url in
                operationStarted.signal()
                await operationGate.wait()
                return url
            }
        }
        try wait(operationStarted, "request did not start")
        let maintenance = resultTask { try await manager.withExclusiveMaintenance { URL(string: "https://maintenance.invalid")! } }
        try await waitUntil("maintenance did not start") {
            await manager.lifecycleSnapshot().isMaintenanceActive
        }

        let replaced = LockedBox(false)
        let replacement = Task {
            await manager.beginReplacingFiles(of: testModel)
            replaced.withValue { $0 = true }
            await manager.finishReplacingFiles(of: testModel)
        }
        for _ in 0..<50 { await Task.yield() }
        try require(!replaced.value, "the swap waits while maintenance runs")

        operationGate.open()
        _ = try await heldRequest.value.get()
        _ = try await maintenance.value.get()
        await replacement.value
        try require(replaced.value, "the swap runs after maintenance")
    }

    // A server left running on the replaced model's old files stops when idle,
    // so the next request starts on the new files.
    private static func testFinishingReplacementRestartsIdleServer() async throws {
        let launches = LockedBox(0)
        let manager = makeManager(launchProcess: { _, _, port, _ in
            launches.withValue { $0 += 1 }
            return (FakeProcess(), port)
        })
        _ = try await manager.withBaseURL(for: testModel) { $0 }
        await manager.beginReplacingFiles(of: testModel)
        await manager.finishReplacingFiles(of: testModel)
        _ = try await manager.withBaseURL(for: testModel) { $0 }
        try require(launches.value == 2, "the next request starts on the new files")
    }

    // The installer runs the swap from its own queue through this bridge; it
    // must run the swap once and pass its error back.
    private static func testBlockingReplacementRunsAndRethrows() async throws {
        struct SwapFailed: Error {}
        let manager = makeManager(launchProcess: { _, _, port, _ in (FakeProcess(), port) })
        let outcome: (ran: Int, rethrew: Bool) = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                var ran = 0
                try? manager.blockingReplaceFiles(of: testModel) { ran += 1 }
                var rethrew = false
                do {
                    try manager.blockingReplaceFiles(of: testModel) { throw SwapFailed() }
                } catch is SwapFailed {
                    rethrew = true
                } catch {}
                continuation.resume(returning: (ran, rethrew))
            }
        }
        try require(outcome.ran == 1, "the swap ran once")
        try require(outcome.rethrew, "the swap's error reached the installer")
        _ = try await manager.withBaseURL(for: testModel) { $0 }
    }

    private static func testDefaultHealthPollAllowsFirstLaunchShaderCompilation() throws {
        let poller = LocalAIHealthPoller.default
        precondition(poller.overallTimeout >= 60, "first launch after an update needs more than 10 s")
        precondition(
            Double(poller.maxAttempts) * poller.cadence >= poller.overallTimeout,
            "the attempt limit must not end polling before the overall timeout"
        )
        precondition(poller.probeTimeout == 1, "each health probe stays short")
    }

    private static func testDefaultHealthPollUsesExplicitShortRequestTimeout() async throws {
        let clock = FakeMonotonicClock()
        let observedTimeouts = LockedBox<[TimeInterval]>([])
        let poller = LocalAIHealthPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            probe: { request in
                observedTimeouts.withValue { $0.append(request.timeoutInterval) }
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: nil
                )!
                return (Data(), response)
            },
            now: { clock.value },
            sleep: { duration in clock.advance(by: duration) }
        )

        let result = await poller.poll(port: 12_345)

        try require(result, "healthy response should complete polling")
        try require(observedTimeouts.value == [1], "health request should use an explicit one-second timeout")
    }

    private static func testHealthPollCannotExceedOverallDeadline() async throws {
        let clock = FakeMonotonicClock()
        let observedTimeouts = LockedBox<[TimeInterval]>([])
        let poller = LocalAIHealthPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            probe: { request in
                observedTimeouts.withValue { $0.append(request.timeoutInterval) }
                clock.advance(by: request.timeoutInterval)
                throw HealthProbeFailure.stalled
            },
            now: { clock.value },
            sleep: { duration in clock.advance(by: duration) }
        )

        let result = await poller.poll(port: 12_345)

        try require(!result, "stalled probes should fail health polling")
        try require(clock.value <= 10.000_001, "health polling exceeded its overall deadline")
        try require(observedTimeouts.value.count <= 50, "health polling exceeded the attempt limit")
        try require(
            observedTimeouts.value.allSatisfy { $0 > 0 && $0 <= 1 },
            "every health request timeout must be short and bounded by the remaining deadline"
        )
    }

    private static func testHealthPollCancellationExitsPromptly() async throws {
        let sleepStarted = DispatchSemaphore(value: 0)
        let completed = DispatchSemaphore(value: 0)
        let result = LockedBox<Bool?>(nil)
        let poller = LocalAIHealthPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            probe: { _ in throw HealthProbeFailure.failed },
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: { _ in
                sleepStarted.signal()
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
        )
        let polling = Task {
            let value = await poller.poll(port: 12_345)
            result.withValue { $0 = value }
            completed.signal()
        }
        try wait(sleepStarted, "health poll did not enter its retry sleep")

        polling.cancel()
        try wait(completed, "cancelled health poll did not exit promptly")
        await polling.value

        try require(result.value == false, "cancelled health poll should report failure")
    }

    private static func testReadinessPollRetriesUntilCompletionResponseSucceeds() async throws {
        let clock = FakeMonotonicClock()
        let observedRequests = LockedBox<[URLRequest]>([])
        let attempts = LockedBox(0)
        let poller = LocalAIReadinessPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            now: { clock.value },
            sleep: { duration in clock.advance(by: duration) }
        )

        let result = await poller.poll(port: 12_345, using: { request in
            observedRequests.withValue { $0.append(request) }
            let attempt = attempts.withValue { value -> Int in
                value += 1
                return value
            }
            if attempt == 1 {
                return (Data("not JSON".utf8), readinessResponse(for: request, statusCode: 200))
            }
            return (Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8), readinessResponse(for: request, statusCode: 200))
        })

        try require(result, "readiness polling retries a transient invalid completion response")
        try require(attempts.value == 2, "readiness polling should stop after the first valid completion")
        try assertFixedSourceFreeReadinessRequests(observedRequests.value)
        try require(
            observedRequests.value.allSatisfy { $0.timeoutInterval == 1 },
            "readiness requests should use the configured short timeout"
        )
    }

    private static func testReadinessPollCannotExceedOverallDeadline() async throws {
        let clock = FakeMonotonicClock()
        let observedTimeouts = LockedBox<[TimeInterval]>([])
        let poller = LocalAIReadinessPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            now: { clock.value },
            sleep: { duration in clock.advance(by: duration) }
        )

        let result = await poller.poll(port: 12_345, using: { request in
            observedTimeouts.withValue { $0.append(request.timeoutInterval) }
            clock.advance(by: request.timeoutInterval)
            throw HealthProbeFailure.stalled
        })

        try require(!result, "stalled completion probes should fail readiness polling")
        try require(clock.value <= 10.000_001, "readiness polling exceeded its overall deadline")
        try require(observedTimeouts.value.count <= 50, "readiness polling exceeded the attempt limit")
        try require(
            observedTimeouts.value.allSatisfy { $0 > 0 && $0 <= 1 },
            "every readiness request timeout must be short and bounded by the remaining deadline"
        )
    }

    private static func testReadinessPollCancellationExitsPromptly() async throws {
        let sleepStarted = DispatchSemaphore(value: 0)
        let completed = DispatchSemaphore(value: 0)
        let result = LockedBox<Bool?>(nil)
        let poller = LocalAIReadinessPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            now: { ProcessInfo.processInfo.systemUptime },
            sleep: { _ in
                sleepStarted.signal()
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
        )
        let polling = Task {
            let value = await poller.poll(port: 12_345, using: { _ in
                throw HealthProbeFailure.failed
            })
            result.withValue { $0 = value }
            completed.signal()
        }
        try wait(sleepStarted, "readiness poll did not enter its retry sleep")

        polling.cancel()
        try wait(completed, "cancelled readiness poll did not exit promptly")
        await polling.value

        try require(result.value == false, "cancelled readiness poll should report failure")
    }

    private static func testReadinessRetryPublishesRunningAfterCompletionSucceeds() async throws {
        let clock = FakeMonotonicClock()
        let process = FakeProcess()
        let attempts = LockedBox(0)
        let snapshots = LockedBox<[LocalAIServerManager.LifecycleSnapshot]>([])
        let poller = LocalAIReadinessPoller(
            overallTimeout: 10,
            probeTimeout: 1,
            cadence: 0.2,
            maxAttempts: 50,
            now: { clock.value },
            sleep: { duration in clock.advance(by: duration) }
        )
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            readinessProbe: { request in
                let attempt = attempts.withValue { value -> Int in
                    value += 1
                    return value
                }
                if attempt == 1 {
                    return (Data("not JSON".utf8), readinessResponse(for: request, statusCode: 200))
                }
                return (Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8), readinessResponse(for: request, statusCode: 200))
            },
            readinessPoller: poller,
            observeLifecycle: { snapshot in
                snapshots.withValue { $0.append(snapshot) }
            }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }

        try require(attempts.value == 2, "manager should retry completion readiness")
        try require(
            snapshots.value.last?.phase == .running,
            "manager should publish running only after completion readiness succeeds"
        )
    }

    private static func testSecondRequestForSameModelReusesRunningProcess() async throws {
        let process = FakeProcess()
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (process, port)
            }
        )

        let firstURL = try await manager.withBaseURL(for: testModel) { $0 }
        let secondURL = try await manager.withBaseURL(for: testModel) { $0 }

        try require(launchCount.value == 1, "same running model should be reused")
        try require(firstURL == secondURL, "reused process should return the same base URL")
    }

    private static func testConcurrentSameModelRequestsCoalesceOneStartup() async throws {
        let process = FakeProcess()
        let healthGate = ControlledHealthPoll()
        let launchCount = LockedBox(0)
        let twoWaitersRegistered = DispatchSemaphore(value: 0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (process, port)
            },
            pollHealth: { _ in await healthGate.poll() },
            observeLifecycle: { snapshot in
                if snapshot.phase == .starting,
                   snapshot.modelID == testModel.id,
                   snapshot.startupWaiterCount == 2 {
                    twoWaitersRegistered.signal()
                }
            }
        )

        let first = Task { try await manager.withBaseURL(for: testModel) { $0 } }
        try healthGate.waitUntilEntered()
        let second = Task { try await manager.withBaseURL(for: testModel) { $0 } }
        try wait(twoWaitersRegistered, "second caller did not join the in-progress startup")

        try require(launchCount.value == 1, "concurrent same-model request launched a second process")
        healthGate.finish(true)
        let firstURL = try await first.value
        let secondURL = try await second.value

        try require(launchCount.value == 1, "concurrent same-model requests must share one startup")
        try require(firstURL == secondURL, "coalesced callers should receive the same URL")
    }

    private static func testCancellingOneOfTwoSameModelWaitersKeepsSharedStartup() async throws {
        let process = FakeProcess()
        let healthGate = ControlledHealthPoll()
        let twoWaitersRegistered = DispatchSemaphore(value: 0)
        let oneWaiterRemaining = DispatchSemaphore(value: 0)
        let sawTwoWaiters = LockedBox(false)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in await healthGate.poll() },
            observeLifecycle: { snapshot in
                guard snapshot.phase == .starting, snapshot.modelID == testModel.id else { return }
                if snapshot.startupWaiterCount == 2 {
                    sawTwoWaiters.withValue { $0 = true }
                    twoWaitersRegistered.signal()
                } else if snapshot.startupWaiterCount == 1, sawTwoWaiters.value {
                    oneWaiterRemaining.signal()
                }
            }
        )

        let cancelledCaller = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try healthGate.waitUntilEntered()
        let survivingCaller = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try wait(twoWaitersRegistered, "two same-model waiters were not registered")

        cancelledCaller.cancel()
        try wait(oneWaiterRemaining, "cancelled waiter was not released from shared startup")
        try require(process.terminateCallCount == 0, "one cancelled waiter must not stop a startup needed by another waiter")

        healthGate.finish(true)
        try requireCancellation(await cancelledCaller.value, "cancelled waiter should receive CancellationError")
        let survivingResult = await survivingCaller.value
        guard case let .success(url) = survivingResult else {
            throw TestFailure("surviving waiter should receive the shared startup URL")
        }
        try require(url.absoluteString.hasSuffix("/v1"), "surviving waiter received an invalid base URL")
        try require(process.isRunning, "shared process should remain running for the surviving waiter")
    }

    private static func testCancellingSoleStartupWaiterCleansProcessAndThrowsCancellation() async throws {
        let process = DelayedExitProcess()
        let healthGate = ControlledHealthPoll()
        let waiterRegistered = DispatchSemaphore(value: 0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in await healthGate.poll() },
            observeLifecycle: { snapshot in
                if snapshot.phase == .starting,
                   snapshot.modelID == testModel.id,
                   snapshot.startupWaiterCount == 1 {
                    waiterRegistered.signal()
                }
            }
        )
        let caller = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try wait(waiterRegistered, "sole startup waiter was not registered")
        try healthGate.waitUntilEntered()

        caller.cancel()
        try process.waitForTerminateRequest()
        let stopping = await manager.lifecycleSnapshot()
        try require(stopping.phase == .stopping, "last waiter cancellation must remain in stopping until process exit")
        try require(stopping.modelID == testModel.id, "stopping snapshot should identify the cancelled launch")

        process.completeTermination()
        try requireCancellation(await caller.value, "sole cancelled waiter should receive CancellationError")
        try require(process.terminateCallCount == 1, "last waiter cancellation should terminate the startup process once")
        let idle = await manager.lifecycleSnapshot()
        try require(idle.phase == .idle, "last waiter cancellation should finish cleanup before returning")
    }

    /// Two imports in a row: post-processing starts one model while the
    /// other import asks for the transcription model. Every request waiting
    /// on the startup must get its server and finish before the switch,
    /// instead of failing as "superseded".
    private static func testDifferentModelDuringStartupLetsEveryWaitingRequestFinishFirst() async throws {
        let firstProcess = FakeProcess()
        let secondProcess = FakeProcess()
        let firstHealth = ControlledHealthPoll()
        let gateA = AsyncGate()
        let gateB = AsyncGate()
        let startedA = DispatchSemaphore(value: 0)
        let startedB = DispatchSemaphore(value: 0)
        let launches = LockedBox<[String]>([])
        let healthCallCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { model, _, port, _ in
                let launchIndex = launches.withValue { records -> Int in
                    records.append(model.id)
                    return records.count
                }
                return (launchIndex == 1 ? firstProcess : secondProcess, port)
            },
            pollHealth: { _ in
                let call = healthCallCount.withValue { count -> Int in
                    count += 1
                    return count
                }
                return call == 1 ? await firstHealth.poll() : true
            }
        )

        let firstA = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                startedA.signal()
                await gateA.wait()
                return url
            }
        }
        try firstHealth.waitUntilEntered()
        let secondA = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                startedB.signal()
                await gateB.wait()
                return url
            }
        }
        try await waitUntil("second same-model request did not join the startup") {
            await manager.lifecycleSnapshot().startupWaiterCount == 2
        }
        let switchRequest = Task { try await manager.withBaseURL(for: otherModel) { $0 } }
        try await waitUntil("model switch did not wait for the pending startup") {
            await manager.pendingStartupSwitchCount() == 1
        }
        try require(firstProcess.terminateCallCount == 0, "a different model must not stop a startup someone is waiting for")
        try require(launches.value == [testModel.id], "replacement launched while the first startup was pending")

        firstHealth.finish(true)
        try wait(startedA, "first waiting request did not get its server")
        try wait(startedB, "second waiting request did not get its server")
        try await waitUntil("model switch did not wait for both requests") {
            await manager.lifecycleSnapshot().isWaitingForActiveRequests
        }
        try require(firstProcess.terminateCallCount == 0, "model switch stopped a process with active operations")

        gateA.open()
        _ = try await firstA.value.get()
        try require(firstProcess.terminateCallCount == 0, "model switch stopped the process while a waiter still held it")
        gateB.open()
        _ = try await secondA.value.get()
        let switchedURL = try await switchRequest.value

        try require(launches.value == [testModel.id, otherModel.id], "models launched in the wrong order")
        try require(firstProcess.terminateCallCount == 1, "first process should stop after its requests")
        try require(secondProcess.isRunning, "second process should remain active")
        try require(switchedURL.absoluteString.hasSuffix("/v1"), "second startup should return a base URL")
    }

    /// A request waiting to switch models can be cancelled without waiting
    /// for the other model's startup to finish.
    private static func testCancellingSwitchWaitingOnStartupReturnsPromptly() async throws {
        let firstProcess = FakeProcess()
        let firstHealth = ControlledHealthPoll()
        let healthCallCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (firstProcess, port) },
            pollHealth: { _ in
                let call = healthCallCount.withValue { count -> Int in
                    count += 1
                    return count
                }
                return call == 1 ? await firstHealth.poll() : true
            }
        )

        let first = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try firstHealth.waitUntilEntered()
        let switchRequest = resultTask { try await manager.withBaseURL(for: otherModel) { $0 } }
        try await waitUntil("model switch did not wait for the pending startup") {
            await manager.pendingStartupSwitchCount() == 1
        }
        switchRequest.cancel()
        let switchResult = await switchRequest.value
        guard case let .failure(error) = switchResult, error is CancellationError else {
            throw TestFailure("cancelled switch should end with CancellationError while the startup is still pending")
        }
        try await waitUntil("cancelled switch should stop waiting") {
            await manager.pendingStartupSwitchCount() == 0
        }
        try require(firstProcess.terminateCallCount == 0, "cancelled switch must not stop the pending startup")

        firstHealth.finish(true)
        _ = try await first.value.get()
    }

    /// After the waiting request finishes, the switch still waits for a slow
    /// process exit before launching the next model.
    private static func testSwitchAfterPendingStartupWaitsForDelayedExit() async throws {
        let firstProcess = DelayedExitProcess()
        let secondProcess = FakeProcess()
        let firstHealth = ControlledHealthPoll()
        let launches = LockedBox<[String]>([])
        let secondLaunch = DispatchSemaphore(value: 0)
        let healthCallCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { model, _, port, _ in
                let launchIndex = launches.withValue { records -> Int in
                    records.append(model.id)
                    return records.count
                }
                if launchIndex == 2 { secondLaunch.signal() }
                return (launchIndex == 1 ? firstProcess : secondProcess, port)
            },
            pollHealth: { _ in
                let call = healthCallCount.withValue { count -> Int in
                    count += 1
                    return count
                }
                return call == 1 ? await firstHealth.poll() : true
            }
        )

        let first = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try firstHealth.waitUntilEntered()
        let second = Task { try await manager.withBaseURL(for: otherModel) { $0 } }
        try await waitUntil("model switch did not wait for the pending startup") {
            await manager.pendingStartupSwitchCount() == 1
        }
        firstHealth.finish(true)
        _ = try await first.value.get()
        try firstProcess.waitForTerminateRequest()

        let stopping = await manager.lifecycleSnapshot()
        try require(stopping.phase == .stopping, "model switch should wait in stopping for delayed process exit")
        try require(launches.value == [testModel.id], "replacement launched before first process exited")

        firstProcess.completeTermination()
        try wait(secondLaunch, "second model did not launch after first process exited")
        let secondURL = try await second.value
        try require(secondURL.absoluteString.hasSuffix("/v1"), "second startup should return a base URL")
        try require(secondProcess.isRunning, "second process should remain active")
    }

    private static func testRequestForDifferentRunningModelWaitsForDelayedExitBeforeLaunchingSecond() async throws {
        let firstProcess = DelayedExitProcess()
        let secondProcess = FakeProcess()
        let launchCount = LockedBox(0)
        let secondLaunch = DispatchSemaphore(value: 0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                if count == 2 { secondLaunch.signal() }
                return (count == 1 ? firstProcess : secondProcess, port)
            }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        let replacement = Task { try await manager.withBaseURL(for: otherModel) { $0 } }
        try firstProcess.waitForTerminateRequest()

        let stopping = await manager.lifecycleSnapshot()
        try require(stopping.phase == .stopping, "running model switch should wait for delayed process exit")
        try require(launchCount.value == 1, "replacement launched before running process exited")

        firstProcess.completeTermination()
        try wait(secondLaunch, "replacement did not launch after old process exit")
        _ = try await replacement.value

        try require(firstProcess.terminateCallCount == 1, "switching models should terminate the old process")
        try require(secondProcess.isRunning, "new model process should remain running")
    }

    private static func testLateOldTerminationCallbackDoesNotClearNewSameModelLaunch() async throws {
        let oldProcess = FakeProcess()
        let newProcess = FakeProcess()
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? oldProcess : newProcess, port)
            }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        oldProcess.simulateCrash(invokeHandler: false)
        let replacementURL = try await manager.withBaseURL(for: testModel) { $0 }

        oldProcess.invokeTerminationHandler()
        let reusedURL = try await manager.withBaseURL(for: testModel) { $0 }

        try require(launchCount.value == 2, "late old callback cleared the newer same-model launch")
        try require(reusedURL == replacementURL, "newer launch should survive the old callback")
        try require(newProcess.isRunning, "new process should still be running")
    }

    private static func testHealthSuccessAfterProcessExitThrowsAndDoesNotPublishProcess() async throws {
        let exitedProcess = FakeProcess()
        let freshProcess = FakeProcess()
        let launchCount = LockedBox(0)
        let healthCallCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? exitedProcess : freshProcess, port)
            },
            pollHealth: { _ in
                let count = healthCallCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                if count == 1 {
                    exitedProcess.simulateCrash()
                }
                return true
            }
        )

        let firstResult = await resultTask { try await manager.withBaseURL(for: testModel) { $0 } }.value
        try requireStartFailed(firstResult, "health success from an exited process must fail startup")

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        try require(launchCount.value == 2, "exited process must not be published as running")
        try require(freshProcess.isRunning, "fresh retry should remain running")
    }

    private static func testUnhealthyStartupTerminatesProcess() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in false }
        )

        let result = await resultTask { try await manager.withBaseURL(for: testModel) { $0 } }.value

        try requireStartFailed(result, "unhealthy startup should throw startFailed")
        try require(process.terminateCallCount == 1, "unhealthy startup should terminate its process")
        try require(!process.isRunning, "unhealthy process should be cleaned up")
    }

    private static func testCrashedProcessRestartsOnNextRequest() async throws {
        let crashedProcess = FakeProcess()
        let freshProcess = FakeProcess()
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? crashedProcess : freshProcess, port)
            }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        crashedProcess.simulateCrash()
        _ = try await manager.withBaseURL(for: testModel) { $0 }

        try require(launchCount.value == 2, "crashed process should be restarted")
        try require(freshProcess.isRunning, "replacement process should be running")
    }

    private static func testStopTerminatesRunningProcess() async throws {
        let process = FakeProcess()
        let manager = makeManager(launchProcess: { _, _, port, _ in (process, port) })

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        await manager.stop()

        try require(process.terminateCallCount == 1, "stop should terminate the running process")
        try require(!process.isRunning, "stop should leave no running process")
    }

    private static func testStopForceTerminatesAfterGraceTimeout() async throws {
        let process = DelayedExitProcess()
        let observedTimeouts = LockedBox<[TimeInterval]>([])
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            terminationGracePeriod: 0.5,
            waitForProcessExit: { process, timeout in
                observedTimeouts.withValue { $0.append(timeout) }
                return !process.isRunning
            }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        await manager.stop()

        try require(process.terminateCallCount == 1, "stop should request graceful termination once")
        try require(process.forceTerminateCallCount == 1, "stop should force-terminate after the grace period expires")
        try require(observedTimeouts.value == [0.5, 0.5], "manager should use the configured timeout before and after force termination")
        try require(!process.isRunning, "force termination should leave no running process")
        let idle = await manager.lifecycleSnapshot()
        try require(idle.phase == .idle, "force-terminated process should leave the manager idle")
    }

    private static func testStopDuringStartupWaitsForDelayedExitCleanup() async throws {
        let process = DelayedExitProcess()
        let healthGate = ControlledHealthPoll()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in await healthGate.poll() }
        )
        let startup = resultTask { try await manager.withBaseURL(for: testModel) { $0 } }
        try healthGate.waitUntilEntered()

        let stopTask = Task { await manager.stop() }
        try process.waitForTerminateRequest()
        let stopping = await manager.lifecycleSnapshot()
        try require(stopping.phase == .stopping, "stop should remain pending while startup process is still running")

        process.completeTermination()
        await stopTask.value
        let result = await startup.value

        try requireFailure(result, "stopped startup should not return a URL")
        try require(process.terminateCallCount == 1, "stop should terminate the startup process")
        try require(!process.isRunning, "startup process should be cleaned before stop returns")
        let idle = await manager.lifecycleSnapshot()
        try require(idle.phase == .idle, "stop should finish in idle after delayed exit cleanup")
    }

    private static func testMaintenanceWaitsForActiveRequestAndRejectsNewStartup() async throws {
        let firstProcess = FakeProcess()
        let secondProcess = FakeProcess()
        let operationGate = AsyncGate()
        let operationStarted = DispatchSemaphore(value: 0)
        let launchCount = LockedBox(0)
        let maintenanceRan = LockedBox(false)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? firstProcess : secondProcess, port)
            }
        )
        let heldOperation = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                operationStarted.signal()
                await operationGate.wait()
                return url
            }
        }
        try wait(operationStarted, "maintenance test operation did not start")

        let maintenance = resultTask {
            try await manager.withExclusiveMaintenance {
                maintenanceRan.withValue { $0 = true }
                return URL(string: "https://maintenance.invalid")!
            }
        }
        try await waitUntil("maintenance barrier did not activate") {
            await manager.lifecycleSnapshot().isMaintenanceActive
        }

        let rejected = await resultTask {
            try await manager.withBaseURL(for: otherModel) { $0 }
        }.value
        try requireModelUnavailable(
            rejected,
            containing: "maintenance",
            and: "progress",
            message: "requests during maintenance should fail before startup"
        )
        try require(launchCount.value == 1, "maintenance allowed a replacement startup")
        try require(!maintenanceRan.value, "maintenance operation ran before the active request drained")

        operationGate.open()
        _ = try await heldOperation.value.get()
        _ = try await maintenance.value.get()
        try require(maintenanceRan.value, "maintenance operation did not run after the request drained")
        try require(!firstProcess.isRunning, "maintenance did not stop the active process")

        _ = try await manager.withBaseURL(for: otherModel) { $0 }
        try require(launchCount.value == 2, "maintenance barrier was not released")
    }

    private static func testMaintenanceCancelsStartupAndBlocksReplacement() async throws {
        let process = DelayedExitProcess()
        let healthGate = ControlledHealthPoll()
        let launchCount = LockedBox(0)
        let maintenanceRan = LockedBox(false)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (process, port)
            },
            pollHealth: { _ in await healthGate.poll() }
        )
        let startup = resultTask {
            try await manager.withBaseURL(for: testModel) { $0 }
        }
        try healthGate.waitUntilEntered()

        let maintenance = resultTask {
            try await manager.withExclusiveMaintenance {
                maintenanceRan.withValue { $0 = true }
                return URL(string: "https://maintenance.invalid")!
            }
        }
        try process.waitForTerminateRequest()
        try await waitUntil("startup maintenance barrier did not activate") {
            await manager.lifecycleSnapshot().isMaintenanceActive
        }

        let rejected = await resultTask {
            try await manager.withBaseURL(for: otherModel) { $0 }
        }.value
        try requireModelUnavailable(
            rejected,
            containing: "maintenance",
            and: "progress",
            message: "maintenance should reject a replacement during startup shutdown"
        )
        try require(launchCount.value == 1, "maintenance launched a second process during startup shutdown")

        healthGate.finish(false)
        process.completeTermination()
        try requireFailure(await startup.value, "maintenance should supersede the startup")
        _ = try await maintenance.value.get()
        try require(maintenanceRan.value, "maintenance operation did not run after startup cleanup")
        try require(!process.isRunning, "maintenance left the startup process running")
    }

    private static func testIdleShutdownTerminatesAfterTimeout() async throws {
        let process = FakeProcess()
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let manager = makeManager(
            idleTimeout: 300,
            launchProcess: { _, _, port, _ in (process, port) },
            now: { clock.value }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        clock.withValue { $0 = $0.addingTimeInterval(301) }
        await manager.shutdownIfIdle()

        try require(process.terminateCallCount == 1, "idle process should be terminated after timeout")
    }

    private static func testIdleShutdownDoesNothingBeforeTimeout() async throws {
        let process = FakeProcess()
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let manager = makeManager(
            idleTimeout: 300,
            launchProcess: { _, _, port, _ in (process, port) },
            now: { clock.value }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        clock.withValue { $0 = $0.addingTimeInterval(299) }
        await manager.shutdownIfIdle()

        try require(process.terminateCallCount == 0, "process should stay running before idle timeout")
    }

    private static func testIdleShutdownDoesNotCancelNewStartupUsingOldTimestamp() async throws {
        let oldProcess = FakeProcess()
        let newProcess = FakeProcess()
        let newHealth = ControlledHealthPoll()
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let launchCount = LockedBox(0)
        let healthCount = LockedBox(0)
        let manager = makeManager(
            idleTimeout: 300,
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? oldProcess : newProcess, port)
            },
            pollHealth: { _ in
                let count = healthCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return count == 1 ? true : await newHealth.poll()
            },
            now: { clock.value }
        )

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        clock.withValue { $0 = Date(timeIntervalSince1970: 299) }
        let newStartup = Task { try await manager.withBaseURL(for: otherModel) { $0 } }
        try newHealth.waitUntilEntered()
        clock.withValue { $0 = Date(timeIntervalSince1970: 301) }

        await manager.shutdownIfIdle()
        let starting = await manager.lifecycleSnapshot()
        try require(starting.phase == .starting, "idle check must not stop an actively requested startup")
        try require(starting.modelID == otherModel.id, "new model should remain the active startup")
        try require(newProcess.terminateCallCount == 0, "old timestamp must not terminate the new startup")

        newHealth.finish(true)
        _ = try await newStartup.value
        try require(newProcess.isRunning, "new startup should complete after idle check")
    }

    private static func testSuccessfulStartupRefreshesIdleTimestampAfterHealthWait() async throws {
        let process = FakeProcess()
        let healthGate = ControlledHealthPoll()
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let manager = makeManager(
            idleTimeout: 300,
            launchProcess: { _, _, port, _ in (process, port) },
            pollHealth: { _ in await healthGate.poll() },
            now: { clock.value }
        )
        let startup = Task { try await manager.withBaseURL(for: testModel) { $0 } }
        try healthGate.waitUntilEntered()
        clock.withValue { $0 = $0.addingTimeInterval(600) }

        healthGate.finish(true)
        _ = try await startup.value
        await manager.shutdownIfIdle()

        try require(process.terminateCallCount == 0, "successful startup must refresh idle time after health completes")
    }

    private static func testHeldOpenOperationBlocksDifferentModelLaunchUntilRelease() async throws {
        let firstProcess = FakeProcess()
        let secondProcess = FakeProcess()
        let operationGate = AsyncGate()
        let operationStarted = DispatchSemaphore(value: 0)
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? firstProcess : secondProcess, port)
            }
        )

        let heldOperation = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                operationStarted.signal()
                await operationGate.wait()
                return url
            }
        }
        try wait(operationStarted, "held operation did not start")

        let replacement = Task { try await manager.withBaseURL(for: otherModel) { $0 } }
        try await waitUntil("model switch did not begin draining the active operation") {
            await manager.lifecycleSnapshot().isWaitingForActiveRequests
        }

        try require(firstProcess.terminateCallCount == 0, "model switch terminated a process with an active operation")
        try require(launchCount.value == 1, "replacement launched before the active operation completed")

        operationGate.open()
        _ = try await heldOperation.value.get()
        _ = try await replacement.value

        try require(firstProcess.terminateCallCount == 1, "released operation should permit the old process to stop")
        try require(launchCount.value == 2, "released operation should permit the replacement launch")
    }

    private static func testCancellingPendingSwitchUnblocksSameModelOperations() async throws {
        let process = FakeProcess()
        let operationGate = AsyncGate()
        let operationStarted = DispatchSemaphore(value: 0)
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                launchCount.withValue { $0 += 1 }
                return (process, port)
            }
        )
        let heldOperation = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                operationStarted.signal()
                await operationGate.wait()
                return url
            }
        }
        try wait(operationStarted, "held operation did not start")
        let replacement = resultTask {
            try await manager.withBaseURL(for: otherModel) { $0 }
        }
        try await waitUntil("model switch did not begin waiting for active requests") {
            await manager.lifecycleSnapshot().isWaitingForActiveRequests
        }

        replacement.cancel()
        try requireCancellation(await replacement.value, "cancelled model switch should exit promptly")
        try await waitUntil("cancelled model switch left the current launch draining") {
            !(await manager.lifecycleSnapshot().isWaitingForActiveRequests)
        }

        _ = try await manager.withBaseURL(for: testModel) { $0 }
        try require(launchCount.value == 1, "same-model operation should reuse the held process")
        try require(process.terminateCallCount == 0, "cancelled switch must not terminate the held process")

        operationGate.open()
        _ = try await heldOperation.value.get()
    }

    private static func testIdleShutdownDoesNotTerminateHeldOpenOperation() async throws {
        let process = FakeProcess()
        let operationGate = AsyncGate()
        let operationStarted = DispatchSemaphore(value: 0)
        let clock = LockedBox(Date(timeIntervalSince1970: 0))
        let manager = makeManager(
            idleTimeout: 300,
            launchProcess: { _, _, port, _ in (process, port) },
            now: { clock.value }
        )
        let heldOperation = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                operationStarted.signal()
                await operationGate.wait()
                return url
            }
        }
        try wait(operationStarted, "held operation did not start")
        clock.withValue { $0 = $0.addingTimeInterval(301) }

        await manager.shutdownIfIdle()

        try require(process.terminateCallCount == 0, "idle shutdown terminated a held-open operation")
        operationGate.open()
        _ = try await heldOperation.value.get()
    }

    private static func testThrownOperationReleasesLease() async throws {
        let firstProcess = FakeProcess()
        let secondProcess = FakeProcess()
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? firstProcess : secondProcess, port)
            }
        )

        let result = await resultTask {
            try await manager.withBaseURL(for: testModel) { _ in
                throw TestFailure("expected operation failure")
            }
        }.value
        try requireFailure(result, "throwing operation should propagate its error")

        _ = try await manager.withBaseURL(for: otherModel) { $0 }
        try require(firstProcess.terminateCallCount == 1, "throwing operation leaked its active request lease")
        try require(launchCount.value == 2, "throwing operation should allow a later model switch")
    }

    private static func testCancelledOperationReleasesLease() async throws {
        let firstProcess = FakeProcess()
        let secondProcess = FakeProcess()
        let operationStarted = DispatchSemaphore(value: 0)
        let launchCount = LockedBox(0)
        let manager = makeManager(
            launchProcess: { _, _, port, _ in
                let count = launchCount.withValue { value -> Int in
                    value += 1
                    return value
                }
                return (count == 1 ? firstProcess : secondProcess, port)
            }
        )
        let operation = resultTask {
            try await manager.withBaseURL(for: testModel) { url in
                operationStarted.signal()
                try await Task.sleep(nanoseconds: 5_000_000_000)
                return url
            }
        }
        try wait(operationStarted, "cancellable operation did not start")

        operation.cancel()
        try requireCancellation(await operation.value, "cancelled operation should propagate cancellation")

        _ = try await manager.withBaseURL(for: otherModel) { $0 }
        try require(firstProcess.terminateCallCount == 1, "cancelled operation leaked its active request lease")
        try require(launchCount.value == 2, "cancelled operation should allow a later model switch")
    }

    private static func testOperationErrorIsPreservedWhileProcessLives() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) }
        )

        do {
            _ = try await manager.withBaseURL(for: testModel) { _ -> URL in
                throw OperationSentinel.failed
            }
            assertionFailure("Expected operation failure")
        } catch OperationSentinel.failed {
            // expected
        }
        let snapshot = await manager.lifecycleSnapshot()
        try require(
            snapshot.activeRequestCount == 0,
            "throwing operation must release its lease while the process lives"
        )
    }

    private static func testOperationErrorBecomesProcessExitedAfterCrash() async throws {
        let process = FakeProcess()
        let manager = makeManager(
            launchProcess: { _, _, port, _ in (process, port) }
        )

        do {
            _ = try await manager.withBaseURL(for: testModel) { _ -> URL in
                process.simulateCrash()
                throw OperationSentinel.failed
            }
            assertionFailure("Expected process-exited failure")
        } catch LocalAIServerManagerError.processExited(let detail) {
            try require(detail.contains(testModel.id), "process-exited detail must identify the model")
        }
        let snapshot = await manager.lifecycleSnapshot()
        try require(snapshot.phase == .idle, "crashed process must clear the matching launch")
        try require(snapshot.activeRequestCount == 0, "crashed operation must release its lease")
    }

    private static func testManagerDeinitTerminatesRunningProcess() async throws {
        let process = FakeProcess()
        var manager: LocalAIServerManager? = makeManager(
            launchProcess: { _, _, port, _ in (process, port) }
        )

        _ = try await manager?.withBaseURL(for: testModel) { $0 }
        manager = nil

        try process.waitForTerminateRequest()
        try require(process.terminateCallCount == 1, "manager deinit should terminate its running process")
    }

    private static func makeManager(
        idleTimeout: TimeInterval = 300,
        launchProcess: @escaping LocalAIServerManager.LaunchProcess,
        pollHealth: @escaping LocalAIServerManager.PollHealth = { _ in true },
        readinessProbe: @escaping LocalAIServerManager.ReadinessProbe = { request in
            let body = Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8)
            return (body, readinessResponse(for: request, statusCode: 200))
        },
        readinessPoller: LocalAIReadinessPoller = LocalAIServerManagerTests.singleAttemptReadinessPoller,
        validateModel: @escaping LocalAIServerManager.ValidateModel = { _ in .ready },
        terminationGracePeriod: TimeInterval = 2,
        waitForProcessExit: @escaping LocalAIServerManager.WaitForProcessExit = { process, _ in
            while process.isRunning {
                await Task.yield()
            }
            return true
        },
        now: @escaping @Sendable () -> Date = { Date(timeIntervalSince1970: 0) },
        observeLifecycle: @escaping LocalAIServerManager.ObserveLifecycle = { _ in }
    ) -> LocalAIServerManager {
        LocalAIServerManager(
            store: LocalAIModelStore(rootDirectory: temporaryRoot()),
            idleTimeout: idleTimeout,
            launchProcess: launchProcess,
            pollHealth: pollHealth,
            readinessProbe: readinessProbe,
            readinessPoller: readinessPoller,
            validateModel: validateModel,
            terminationGracePeriod: terminationGracePeriod,
            waitForProcessExit: waitForProcessExit,
            now: now,
            observeLifecycle: observeLifecycle
        )
    }

    private static let singleAttemptReadinessPoller = LocalAIReadinessPoller(
        overallTimeout: 1,
        probeTimeout: 1,
        cadence: 0.2,
        maxAttempts: 1,
        now: { ProcessInfo.processInfo.systemUptime },
        sleep: { duration in
            let nanoseconds = UInt64(max(0, duration) * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        }
    )

    private static let successfulReadinessProbe: LocalAIServerManager.ReadinessProbe = { request in
        let body = Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8)
        return (body, Self.readinessResponse(for: request, statusCode: 200))
    }

    private static func readinessResponse(for request: URLRequest, statusCode: Int) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: nil
        )!
    }

    private static func assertFixedSourceFreeReadinessRequest(
        _ requests: [URLRequest]
    ) throws {
        try require(requests.count == 1, "startup must perform exactly one readiness probe")
        try assertFixedSourceFreeReadinessRequests(requests)
    }

    private static func assertFixedSourceFreeReadinessRequests(
        _ requests: [URLRequest]
    ) throws {
        try require(!requests.isEmpty, "startup must perform a readiness probe")
        for request in requests {
            try require(request.url?.scheme == "http", "readiness probe must use loopback HTTP")
            try require(request.url?.host == "127.0.0.1", "readiness probe must target loopback")
            try require(request.url?.path == "/v1/chat/completions", "readiness probe must use chat completions")
            try require(request.httpMethod == "POST", "readiness probe must use POST")
            try require(request.value(forHTTPHeaderField: "Authorization") == nil, "readiness probe must not send authorization")
            guard let body = request.httpBody,
                  let payload = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let messages = payload["messages"] as? [[String: String]] else {
                throw TestFailure("readiness probe must encode the fixed JSON request")
            }
            try require(payload["model"] as? String == "local", "readiness probe model must be local")
            try require((payload["temperature"] as? NSNumber)?.intValue == 0, "readiness probe temperature must be zero")
            try require((payload["max_completion_tokens"] as? NSNumber)?.intValue == 8, "readiness probe completion limit must be eight")
            try require((payload["max_tokens"] as? NSNumber)?.intValue == 8, "readiness probe legacy completion limit must be eight")
            try require(
                messages == [
                    ["role": "system", "content": "Reply with OK."],
                    ["role": "user", "content": "ready"]
                ],
                "readiness probe must contain only the fixed messages"
            )
            let readinessProbeContainsUserData = String(decoding: body, as: UTF8.self).contains("/Users/private")
                || String(decoding: body, as: UTF8.self).contains("PRIVATE_TRANSCRIPT")
            try require(!readinessProbeContainsUserData, "readiness probe contains no source data")
        }
    }

    private static func resultTask(
        _ operation: @escaping @Sendable () async throws -> URL
    ) -> Task<Result<URL, Error>, Never> {
        Task {
            do {
                return .success(try await operation())
            } catch {
                return .failure(error)
            }
        }
    }

    private static func requireStartFailed(_ result: Result<URL, Error>, _ message: String) throws {
        guard case let .failure(error) = result,
              case LocalAIServerManagerError.startFailed = error else {
            throw TestFailure(message)
        }
    }

    private static func requireFailure(_ result: Result<URL, Error>, _ message: String) throws {
        guard case .failure = result else { throw TestFailure(message) }
    }

    private static func requireModelUnavailable(
        _ result: Result<URL, Error>,
        containing firstDetail: String,
        and secondDetail: String,
        message: String
    ) throws {
        guard case let .failure(error) = result,
              case let LocalAIServerManagerError.modelUnavailable(detail) = error,
              detail.contains(firstDetail),
              detail.contains(secondDetail) else {
            throw TestFailure(message)
        }
    }

    private static func requireModelCorrupt(
        _ result: Result<URL, Error>,
        containing firstDetail: String,
        and secondDetail: String,
        message: String
    ) throws {
        guard case let .failure(error) = result,
              case let LocalAIServerManagerError.modelCorrupt(detail) = error,
              detail.contains(firstDetail),
              detail.contains(secondDetail) else {
            throw TestFailure(message)
        }
    }

    private static func requireCancellation(_ result: Result<URL, Error>, _ message: String) throws {
        guard case let .failure(error) = result, error is CancellationError else {
            throw TestFailure(message)
        }
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw TestFailure(message) }
    }

    private static func wait(_ semaphore: DispatchSemaphore, _ message: String) throws {
        guard semaphore.wait(timeout: .now() + 2) == .success else { throw TestFailure(message) }
    }

    private static func waitUntil(
        _ message: String,
        condition: @escaping @Sendable () async -> Bool
    ) async throws {
        for _ in 0..<200 {
            if await condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw TestFailure(message)
    }

    private static func temporaryRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private static let testModel = model(id: "test-model", artifactNames: ["test-model.gguf"])
    private static let otherModel = model(id: "other-model", artifactNames: ["other-model.gguf"])
    private static let speechModel = LocalAIModel(
        id: "speech-model",
        displayName: "speech-model",
        description: "Test speech model",
        artifacts: [
            LocalAIModelArtifact(
                downloadURL: URL(string: "https://example.com/speech-model.gguf")!,
                expectedFileName: "speech-model.gguf",
                approximateBytes: 16,
                checksumSHA256: String(repeating: "0", count: 64)
            )
        ],
        approximateResidentRAMBytes: 32,
        transcriptionRequestFormat: .qwen3ASRChatCompletions
    )
    private static let multiArtifactModel = model(
        id: "multi-model",
        artifactNames: ["multi-model-00001-of-00002.gguf", "multi-model-00002-of-00002.gguf"]
    )

    private static func model(id: String, artifactNames: [String]) -> LocalAIModel {
        LocalAIModel(
            id: id,
            displayName: id,
            description: "Test model",
            artifacts: artifactNames.map { name in
                LocalAIModelArtifact(
                    downloadURL: URL(string: "https://example.com/\(name)")!,
                    expectedFileName: name,
                    approximateBytes: 16,
                    checksumSHA256: String(repeating: "0", count: 64)
                )
            },
            approximateResidentRAMBytes: 32
        )
    }

    private static func validatedModel(id: String, contents: [Data]) -> LocalAIModel {
        LocalAIModel(
            id: id,
            displayName: id,
            description: "Validated test model",
            artifacts: contents.enumerated().map { index, data in
                LocalAIModelArtifact(
                    downloadURL: URL(string: "https://example.com/\(id)-\(index).gguf")!,
                    expectedFileName: "\(id)-\(index).gguf",
                    approximateBytes: Int64(data.count),
                    checksumSHA256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                )
            },
            approximateResidentRAMBytes: 32
        )
    }

    private static func directoryEntryExists(at url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}

private enum OperationSentinel: Error, Equatable {
    case failed
}

private enum HealthProbeFailure: Error {
    case failed
    case stalled
}

private final class FakeMonotonicClock: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: TimeInterval = 0

    var value: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    func advance(by duration: TimeInterval) {
        lock.lock()
        storedValue += duration
        lock.unlock()
    }
}

private struct LaunchRecord {
    let modelID: String
    let modelURL: URL
    let port: UInt16
    let contextSize: Int
}

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Value

    init(_ value: Value) {
        storedValue = value
    }

    var value: Value {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }

    @discardableResult
    func withValue<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&storedValue)
    }
}

private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeImmediately: Bool
            lock.lock()
            if isOpen {
                resumeImmediately = true
            } else {
                continuations.append(continuation)
                resumeImmediately = false
            }
            lock.unlock()
            if resumeImmediately { continuation.resume() }
        }
    }

    func open() {
        let pending: [CheckedContinuation<Void, Never>]
        lock.lock()
        guard !isOpen else {
            lock.unlock()
            return
        }
        isOpen = true
        pending = continuations
        continuations.removeAll()
        lock.unlock()
        for continuation in pending { continuation.resume() }
    }
}

private final class ControlledHealthPoll: @unchecked Sendable {
    private let lock = NSLock()
    private let entered = DispatchSemaphore(value: 0)
    private var continuation: CheckedContinuation<Bool, Never>?
    private var resolvedResult: Bool?

    func poll() async -> Bool {
        entered.signal()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let immediateResult: Bool?
                lock.lock()
                if let resolvedResult {
                    immediateResult = resolvedResult
                } else {
                    self.continuation = continuation
                    immediateResult = nil
                }
                lock.unlock()
                if let immediateResult {
                    continuation.resume(returning: immediateResult)
                }
            }
        } onCancel: {
            self.finish(false)
        }
    }

    func waitUntilEntered() throws {
        guard entered.wait(timeout: .now() + 2) == .success else {
            throw TestFailure("health poll did not start")
        }
    }

    func finish(_ result: Bool) {
        let continuationToResume: CheckedContinuation<Bool, Never>?
        lock.lock()
        if resolvedResult == nil {
            resolvedResult = result
            continuationToResume = continuation
            continuation = nil
        } else {
            continuationToResume = nil
        }
        lock.unlock()
        continuationToResume?.resume(returning: result)
    }
}

private final class FakeProcess: LocalAIServerProcess, @unchecked Sendable {
    private let lock = NSLock()
    private let terminateRequested = DispatchSemaphore(value: 0)
    private var running = true
    private var terminationHandler: (() -> Void)?
    private var storedTerminateCallCount = 0

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var terminateCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedTerminateCallCount
    }

    func recentDiagnostics() -> LocalAIDiagnostics {
        LocalAIDiagnostics(category: .none, trailingLines: [])
    }

    func terminate() {
        let handler: (() -> Void)?
        lock.lock()
        storedTerminateCallCount += 1
        running = false
        handler = terminationHandler
        lock.unlock()
        terminateRequested.signal()
        handler?()
    }

    func forceTerminate() {
        let handler: (() -> Void)?
        lock.lock()
        running = false
        handler = terminationHandler
        lock.unlock()
        handler?()
    }

    func waitForTerminateRequest() throws {
        guard terminateRequested.wait(timeout: .now() + 2) == .success else {
            throw TestFailure("process terminate was not requested")
        }
    }

    func setTerminationHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        terminationHandler = handler
        lock.unlock()
    }

    func simulateCrash(invokeHandler: Bool = true) {
        let handler: (() -> Void)?
        lock.lock()
        running = false
        handler = invokeHandler ? terminationHandler : nil
        lock.unlock()
        handler?()
    }

    func invokeTerminationHandler() {
        lock.lock()
        let handler = terminationHandler
        lock.unlock()
        handler?()
    }
}

private final class DelayedExitProcess: LocalAIServerProcess, @unchecked Sendable {
    private let lock = NSLock()
    private let terminateRequested = DispatchSemaphore(value: 0)
    private var running = true
    private var terminationHandler: (() -> Void)?
    private var storedTerminateCallCount = 0
    private var storedForceTerminateCallCount = 0

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var terminateCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedTerminateCallCount
    }

    var forceTerminateCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedForceTerminateCallCount
    }

    func recentDiagnostics() -> LocalAIDiagnostics {
        LocalAIDiagnostics(category: .none, trailingLines: [])
    }

    func terminate() {
        lock.lock()
        storedTerminateCallCount += 1
        lock.unlock()
        terminateRequested.signal()
    }

    func forceTerminate() {
        let handler: (() -> Void)?
        lock.lock()
        storedForceTerminateCallCount += 1
        running = false
        handler = terminationHandler
        lock.unlock()
        handler?()
    }

    func setTerminationHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        terminationHandler = handler
        lock.unlock()
    }

    func waitForTerminateRequest() throws {
        guard terminateRequested.wait(timeout: .now() + 2) == .success else {
            throw TestFailure("delayed process terminate was not requested")
        }
    }

    func completeTermination() {
        let handler: (() -> Void)?
        lock.lock()
        running = false
        handler = terminationHandler
        lock.unlock()
        handler?()
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }

    init(_ message: String) {
        self.message = message
    }
}
