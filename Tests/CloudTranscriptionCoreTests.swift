import Foundation
import QuillAudioFormatCore
import QuillProviderCore

@main
struct CloudTranscriptionCoreTests {
    static func main() async {
        do {
            try classifiesRetryableURLErrors()
            try classifiesHTTPFailures()
            try respectsShortRetryAfter()
            try treatsQuotaAndAuthenticationAsTerminal()
            try stopsAfterRetryBudgetIsExhausted()
            try calculatesSizeAwareAttemptTimeout()
            try await coordinatorRunsSequentiallyAfterDurableCheckpoint()
            try await coordinatorRetriesOnlyTheCurrentChunk()
            try await coordinatorResumesCompatibleCheckpointPrefix()
            try await checkpointFailureSuppressesTheNextRequest()
            try await terminalFailureSuppressesLaterChunks()
            try await materializationFailureRecordsLocalIOAndSuppressesRequest()
            try await cancellationCleansMaterializedChunk()
            try classifiesLocalChunkFailures()
            try await truncatedChunkIsSplitIntoHalves()
            try await truncationBeyondDepthFailsAndKeepsEarlierChunks()
            try await runtimeFailureRetriesCurrentChunkAndProgressIsMonotonic()
            try await emptyChunkTextIsSkippedInAssembly()
            try await aheadChunkFinishingFirstKeepsOrder()
            try await aheadChunkFailureIsItsFirstTryAtItsTurn()
            try await currentChunkFailureStopsTheAheadChunk()
            try await aheadChunkTerminalFailureKeepsEarlierChunks()
            try await cancellingStopsBothRequests()
            try await resumingWithLookAheadSkipsSavedChunks()
            print("CloudTranscriptionCoreTests passed")
        } catch {
            fputs("CloudTranscriptionCoreTests failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func classifiesRetryableURLErrors() throws {
        let policy = makePolicy()
        let retryable: [URLError.Code] = [
            .timedOut,
            .networkConnectionLost,
            .notConnectedToInternet,
            .cannotConnectToHost,
            .cannotFindHost,
            .dnsLookupFailed
        ]
        for code in retryable {
            let decision = policy.decision(
                for: URLError(code),
                completedAttemptCount: 1
            )
            try expectEqual(decision.shouldRetry, true, "retry URL error \(code)")
            try expectEqual(decision.category, .transientNetwork, "URL category \(code)")
            try expectEqual(decision.delaySeconds, 1.25, "URL delay \(code)")
        }

        let certificate = policy.decision(
            for: URLError(.serverCertificateUntrusted),
            completedAttemptCount: 1
        )
        try expectEqual(certificate.shouldRetry, false, "certificate terminal")
        try expectEqual(certificate.category, .invalidRequest, "certificate category")

        let cancelled = policy.decision(
            for: CancellationError(),
            completedAttemptCount: 1
        )
        try expectEqual(cancelled.shouldRetry, false, "cancellation terminal")
        try expectEqual(cancelled.category, .cancelled, "cancellation category")

        let cancelledURLRequest = policy.decision(
            for: URLError(.cancelled),
            completedAttemptCount: 1
        )
        try expectEqual(cancelledURLRequest.shouldRetry, false, "cancelled URL request terminal")
        try expectEqual(cancelledURLRequest.category, .cancelled, "cancelled URL request category")
    }

    private static func classifiesHTTPFailures() throws {
        let policy = makePolicy()
        for status in [408, 500, 503] {
            let decision = policy.decision(
                for: CloudTranscriptionHTTPFailure(statusCode: status),
                completedAttemptCount: 1
            )
            try expectEqual(decision.shouldRetry, true, "HTTP \(status) retry")
            let expected: CloudTranscriptionFailureCategory = status == 408
                ? .transientNetwork
                : .providerUnavailable
            try expectEqual(decision.category, expected, "HTTP \(status) category")
        }

        let temporaryRateLimit = policy.decision(
            for: CloudTranscriptionHTTPFailure(
                statusCode: 429,
                providerCode: "rate_limit_exceeded"
            ),
            completedAttemptCount: 1
        )
        try expectEqual(temporaryRateLimit.shouldRetry, true, "temporary 429 retry")
        try expectEqual(temporaryRateLimit.category, .rateLimited, "temporary 429 category")

        let terminalCases: [(Int, CloudTranscriptionFailureCategory)] = [
            (400, .invalidRequest),
            (401, .authentication),
            (403, .authentication),
            (404, .invalidRequest),
            (413, .payloadTooLarge),
            (415, .invalidRequest),
            (422, .invalidRequest)
        ]
        for (status, category) in terminalCases {
            let decision = policy.decision(
                for: CloudTranscriptionHTTPFailure(statusCode: status),
                completedAttemptCount: 1
            )
            try expectEqual(decision.shouldRetry, false, "HTTP \(status) terminal")
            try expectEqual(decision.category, category, "HTTP \(status) category")
        }
    }

    private static func respectsShortRetryAfter() throws {
        let decision = makePolicy().decision(
            for: CloudTranscriptionHTTPFailure(
                statusCode: 429,
                retryAfterSeconds: 12,
                providerCode: "rate_limit_exceeded"
            ),
            completedAttemptCount: 2
        )
        try expectEqual(decision.shouldRetry, true, "Retry-After retry")
        try expectEqual(decision.delaySeconds, 12, "Retry-After delay")

        let tooLong = makePolicy().decision(
            for: CloudTranscriptionHTTPFailure(
                statusCode: 429,
                retryAfterSeconds: 61,
                providerCode: "rate_limit_exceeded"
            ),
            completedAttemptCount: 1
        )
        try expectEqual(tooLong.shouldRetry, false, "long Retry-After terminal")
        try expectEqual(tooLong.category, .rateLimited, "long Retry-After category")
    }

    private static func treatsQuotaAndAuthenticationAsTerminal() throws {
        let policy = makePolicy()
        let quota = policy.decision(
            for: CloudTranscriptionHTTPFailure(
                statusCode: 429,
                providerCode: "insufficient_quota",
                providerType: "insufficient_quota"
            ),
            completedAttemptCount: 1
        )
        try expectEqual(quota.shouldRetry, false, "quota terminal")
        try expectEqual(quota.category, .quotaExhausted, "quota category")
    }

    private static func stopsAfterRetryBudgetIsExhausted() throws {
        let decision = makePolicy().decision(
            for: URLError(.timedOut),
            completedAttemptCount: 3
        )
        try expectEqual(decision.shouldRetry, false, "retry budget terminal")
        try expectEqual(decision.category, .retryExhausted, "retry budget category")
        try expectEqual(decision.delaySeconds, nil, "retry budget delay")
    }

    private static func calculatesSizeAwareAttemptTimeout() throws {
        let policy = makePolicy()
        try expectEqual(
            policy.attemptTimeout(
                encodedByteCount: 0,
                minimum: 20,
                maximum: 300
            ),
            20,
            "base timeout"
        )
        try expectEqual(
            policy.attemptTimeout(
                encodedByteCount: 131_072,
                minimum: 30,
                maximum: 300
            ),
            30,
            "configured minimum"
        )
        try expectEqual(
            policy.attemptTimeout(
                encodedByteCount: 131_072 * 400,
                minimum: 20,
                maximum: 300
            ),
            300,
            "timeout cap"
        )
    }

    private static func coordinatorRunsSequentiallyAfterDurableCheckpoint() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        let core = makeCore(temporaryRoot: fixture.temporaryRoot)
        let result = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in
                let index = try chunkIndex(from: url)
                await events.append("request:\(index)")
                return ["zero", "one", "two"][index]
            },
            progress: { _ in }
        )
        try expectEqual(result, "zero one two", "ordered transcript")
        try expectEqual(
            await events.values(),
            ["request:0", "save:1", "request:1", "save:2", "request:2", "save:3"],
            "request/checkpoint ordering"
        )
    }

    private static func coordinatorRetriesOnlyTheCurrentChunk() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let delays = DoubleRecorder()
        let attempts = AttemptRecorder()
        let store = TestCheckpointStore()
        let core = makeCore(
            temporaryRoot: fixture.temporaryRoot,
            sleep: { delay in await delays.append(delay) }
        )
        let result = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in
                let index = try chunkIndex(from: url)
                await requests.append(index)
                let attempt = await attempts.next(for: index)
                if index == 1, attempt == 1 {
                    throw URLError(.networkConnectionLost)
                }
                return ["zero", "one", "two"][index]
            },
            progress: { _ in }
        )
        try expectEqual(result, "zero one two", "retry ordered transcript")
        try expectEqual(await requests.values(), [0, 1, 1, 2], "retry request indices")
        try expectEqual(await delays.values(), [1.0], "retry delays")
    }

    private static func coordinatorResumesCompatibleCheckpointPrefix() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let store = TestCheckpointStore(
            checkpoint: CloudTranscriptionCheckpoint(
                identity: fixture.identity,
                completedRawTranscripts: [" zero "]
            )
        )
        let result = try await makeCore(
            temporaryRoot: fixture.temporaryRoot
        ).transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in
                let index = try chunkIndex(from: url)
                await requests.append(index)
                return index == 1 ? " one  " : "two"
            },
            progress: { _ in }
        )
        try expectEqual(result, "zero one two", "resumed transcript")
        try expectEqual(await requests.values(), [1, 2], "resumed request indices")
    }

    private static func checkpointFailureSuppressesTheNextRequest() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let store = TestCheckpointStore(failingSaveNumber: 1)
        do {
            _ = try await makeCore(
                temporaryRoot: fixture.temporaryRoot
            ).transcribe(
                sourceURL: fixture.sourceURL,
                sourceLayout: fixture.sourceLayout,
                sourceIdentity: fixture.sourceIdentity,
                plan: fixture.plan,
                identity: fixture.identity,
                multipart: fixture.multipart,
                checkpointStore: store,
                request: { url, _ in
                    let index = try chunkIndex(from: url)
                    await requests.append(index)
                    return "chunk"
                },
                progress: { _ in }
            )
            throw TestFailure("checkpoint failure must stop the job")
        } catch TestStoreError.saveFailed {
            // expected
        }
        try expectEqual(await requests.values(), [0], "checkpoint failure request count")
    }

    private static func terminalFailureSuppressesLaterChunks() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let store = TestCheckpointStore()
        do {
            _ = try await makeCore(
                temporaryRoot: fixture.temporaryRoot
            ).transcribe(
                sourceURL: fixture.sourceURL,
                sourceLayout: fixture.sourceLayout,
                sourceIdentity: fixture.sourceIdentity,
                plan: fixture.plan,
                identity: fixture.identity,
                multipart: fixture.multipart,
                checkpointStore: store,
                request: { url, _ in
                    await requests.append(try chunkIndex(from: url))
                    throw CloudTranscriptionHTTPFailure(statusCode: 401)
                },
                progress: { _ in }
            )
            throw TestFailure("terminal HTTP failure must stop the job")
        } catch let error as CloudTranscriptionHTTPFailure {
            try expectEqual(error.statusCode, 401, "terminal status")
        }
        try expectEqual(await requests.values(), [0], "terminal failure request count")
        try expectEqual(await store.failures(), [.authentication], "terminal failure category")
    }

    private static func materializationFailureRecordsLocalIOAndSuppressesRequest() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let store = TestCheckpointStore()
        let failingMaterializer = CloudTranscriptionChunkMaterializer(
            temporaryRoot: fixture.temporaryRoot,
            copyBufferByteCount: 3,
            closeOutput: { _ in throw TestMaterializationError.closeFailed }
        )
        do {
            _ = try await makeCore(
                materializer: failingMaterializer
            ).transcribe(
                sourceURL: fixture.sourceURL,
                sourceLayout: fixture.sourceLayout,
                sourceIdentity: fixture.sourceIdentity,
                plan: fixture.plan,
                identity: fixture.identity,
                multipart: fixture.multipart,
                checkpointStore: store,
                request: { url, _ in
                    await requests.append(try chunkIndex(from: url))
                    return "unexpected"
                },
                progress: { _ in }
            )
            throw TestFailure("materialization failure must stop the job")
        } catch TestMaterializationError.closeFailed {
            // expected
        }
        try expectEqual(await requests.values(), [], "materialization failure request count")
        try expectEqual(await store.failures(), [.localIO], "materialization failure category")
    }

    private static func cancellationCleansMaterializedChunk() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let store = TestCheckpointStore()
        do {
            _ = try await makeCore(
                temporaryRoot: fixture.temporaryRoot
            ).transcribe(
                sourceURL: fixture.sourceURL,
                sourceLayout: fixture.sourceLayout,
                sourceIdentity: fixture.sourceIdentity,
                plan: fixture.plan,
                identity: fixture.identity,
                multipart: fixture.multipart,
                checkpointStore: store,
                request: { _, _ in throw CancellationError() },
                progress: { _ in }
            )
            throw TestFailure("cancellation must propagate")
        } catch is CancellationError {
            // expected
        }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: fixture.temporaryRoot,
            includingPropertiesForKeys: nil
        )) ?? []
        try expectEqual(contents.count, 0, "cancellation temp cleanup")
        try expectEqual(await store.failures(), [.cancelled], "cancellation category")
    }

    private static func classifiesLocalChunkFailures() throws {
        let policy = makePolicy()
        let runtime = policy.decision(
            for: TranscriptionChunkRuntimeFailure(reason: "processExited"),
            completedAttemptCount: 1
        )
        try expectEqual(runtime.shouldRetry, true, "runtime failure retries")
        try expectEqual(runtime.category, .providerUnavailable, "runtime category")

        let truncated = policy.decision(
            for: TranscriptionChunkTruncatedFailure(),
            completedAttemptCount: 1
        )
        try expectEqual(truncated.shouldRetry, false, "truncation is not retried as-is")
        try expectEqual(truncated.category, .invalidResponse, "truncation category")
    }

    private static func truncatedChunkIsSplitIntoHalves() async throws {
        let fixture = try makeSplitFixture(frameCount: 8)
        defer { fixture.cleanup() }
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        let core = makeLocalCore(temporaryRoot: fixture.temporaryRoot)
        let result = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            sizing: .rawWAV,
            checkpointStore: store,
            request: { url, _ in
                let frames = try frameCount(of: url)
                await events.append("request:\(frames)")
                if frames == 8 { throw TranscriptionChunkTruncatedFailure() }
                return frames == 4 ? "half" : "?"
            },
            progress: { _ in }
        )
        try expectEqual(result, "half half", "halves joined in order")
        try expectEqual(
            await events.values(),
            ["request:8", "request:4", "request:4", "save:1"],
            "one checkpoint for the whole chunk"
        )
    }

    private static func truncationBeyondDepthFailsAndKeepsEarlierChunks() async throws {
        let fixture = try makeSplitFixture(frameCount: 8)
        defer { fixture.cleanup() }
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        let core = makeLocalCore(temporaryRoot: fixture.temporaryRoot)
        do {
            _ = try await core.transcribe(
                sourceURL: fixture.sourceURL,
                sourceLayout: fixture.sourceLayout,
                sourceIdentity: fixture.sourceIdentity,
                plan: fixture.plan,
                identity: fixture.identity,
                sizing: .rawWAV,
                checkpointStore: store,
                request: { url, _ in
                    await events.append("request:\(try frameCount(of: url))")
                    throw TranscriptionChunkTruncatedFailure()
                },
                progress: { _ in }
            )
            throw TestFailure("expected truncation failure")
        } catch is TranscriptionChunkTruncatedFailure {
        }
        // depth 0: 8 frames; depth 1: 4 frames (first half fails, stop);
        // depth 2: 2 frames (first quarter fails, depth exhausted -> throw)
        try expectEqual(
            await events.values(),
            ["request:8", "request:4", "request:2", "failure:invalidResponse"],
            "splits stop at depth 2"
        )

        // With text, the smallest pieces keep what was heard.
        let kept = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            sizing: .rawWAV,
            checkpointStore: TestCheckpointStore(events: EventRecorder()),
            request: { url, _ in
                throw TranscriptionChunkTruncatedFailure(partialText: "part\(try frameCount(of: url))")
            },
            progress: { _ in }
        )
        try expectEqual(kept, "part2 part2 part2 part2", "partial text is kept at depth 2")

        // Noise the model only filled with blanks is an empty piece, not a
        // failed recording; a longer piece is cut where it is quiet.
        let long = try makeSplitFixture(frameCount: 48_000)
        defer { long.cleanup() }
        let requests = EventRecorder()
        let noise = try await makeLocalCore(temporaryRoot: long.temporaryRoot, frameCount: 48_000).transcribe(
            sourceURL: long.sourceURL,
            sourceLayout: long.sourceLayout,
            sourceIdentity: long.sourceIdentity,
            plan: long.plan,
            identity: long.identity,
            sizing: .rawWAV,
            checkpointStore: TestCheckpointStore(events: EventRecorder()),
            request: { url, _ in
                let frames = try frameCount(of: url)
                await requests.append("\(frames)")
                if frames == 16_800 { return "heard" }
                throw TranscriptionChunkTruncatedFailure(partialText: "")
            },
            progress: { _ in }
        )
        try expectEqual(noise, "heard", "blank pieces are left out")
        try expectEqual(Array(await requests.values().prefix(3)), ["48000", "16800", "31200"], "cut at the quiet spot")
    }

    private static func runtimeFailureRetriesCurrentChunkAndProgressIsMonotonic() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        let attempts = AttemptCounter()
        let progressValues = ProgressRecorder()
        let core = makeCore(temporaryRoot: fixture.temporaryRoot)
        let result = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in
                let index = try chunkIndex(from: url)
                if index == 1, await attempts.next() == 1 {
                    throw TranscriptionChunkRuntimeFailure(reason: "processExited")
                }
                return ["zero", "one", "two"][index]
            },
            progress: { progressValues.append($0) }
        )
        try expectEqual(result, "zero one two", "retried chunk completes")
        let completedCounts = progressValues.values().compactMap { event -> Int? in
            switch event {
            case .preparing: return 0
            case .planned(let completed, _): return completed
            case .uploading(let index, _, _): return index
            case .completed(let total): return total
            }
        }
        try expectEqual(completedCounts, completedCounts.sorted(), "progress never decreases")
    }

    private static func emptyChunkTextIsSkippedInAssembly() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let store = TestCheckpointStore(events: EventRecorder())
        let core = makeCore(temporaryRoot: fixture.temporaryRoot)
        let result = try await core.transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in
                ["zero", "", "two"][try chunkIndex(from: url)]
            },
            progress: { _ in }
        )
        try expectEqual(result, "zero two", "empty chunk adds no extra space")
    }

    // MARK: Two chunks at once

    private static func runLookAhead(
        _ fixture: CoordinatorFixture,
        store: TestCheckpointStore,
        progress: @escaping @Sendable (CloudTranscriptionProgress) -> Void = { _ in },
        request: @escaping @Sendable (Int) async throws -> String
    ) async throws -> String {
        try await makeCore(
            temporaryRoot: fixture.temporaryRoot,
            requestsNextChunkAhead: true
        ).transcribe(
            sourceURL: fixture.sourceURL,
            sourceLayout: fixture.sourceLayout,
            sourceIdentity: fixture.sourceIdentity,
            plan: fixture.plan,
            identity: fixture.identity,
            multipart: fixture.multipart,
            checkpointStore: store,
            request: { url, _ in try await request(try chunkIndex(from: url)) },
            progress: progress
        )
    }

    private static func aheadChunkFinishingFirstKeepsOrder() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        let firstStarted = Gate()
        let secondDone = Gate()
        let running = RunningCounter()
        let progress = ProgressRecorder()
        let result = try await runLookAhead(
            fixture, store: store, progress: { progress.append($0) }
        ) { index in
            await running.start()
            if index == 0 {
                await firstStarted.open()
                try await secondDone.wait()
            }
            if index == 1 { try await firstStarted.wait() }
            await events.append("done:\(index)")
            await running.stop()
            if index == 1 { await secondDone.open() }
            return ["zero", "one", "two"][index]
        }
        try expectEqual(result, "zero one two", "text stays in order")
        let recorded = await events.values()
        try expectEqual(Array(recorded.prefix(3)), ["done:1", "done:0", "save:1"], "nothing is saved before the first chunk")
        try expectEqual(recorded.filter { $0.hasPrefix("save") }, ["save:1", "save:2", "save:3"], "saves in order")
        try expectEqual(await running.most, 2, "never more than two at once")
        try expectEqual(progress.values(), [
            .planned(completed: 0, total: 3),
            .uploading(index: 0, total: 3, attempt: 1),
            .uploading(index: 1, total: 3, attempt: 1),
            .uploading(index: 2, total: 3, attempt: 1),
            .completed(total: 3)
        ], "progress reads as one at a time")
    }

    private static func aheadChunkFailureIsItsFirstTryAtItsTurn() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let attempts = AttemptRecorder()
        let requests = IntegerRecorder()
        let secondFailed = Gate()
        let store = TestCheckpointStore()
        let progress = ProgressRecorder()
        let result = try await runLookAhead(
            fixture, store: store, progress: { progress.append($0) }
        ) { index in
            await requests.append(index)
            let attempt = await attempts.next(for: index)
            if index == 0 { try await secondFailed.wait() }
            if index == 1, attempt == 1 {
                await secondFailed.open()
                throw URLError(.networkConnectionLost)
            }
            return ["zero", "one", "two"][index]
        }
        try expectEqual(result, "zero one two", "retried text stays in order")
        try expectEqual(await requests.values().sorted(), [0, 1, 1, 2], "only the failed chunk is asked again")
        try expectEqual(
            progress.values().contains(.uploading(index: 1, total: 3, attempt: 2)), true,
            "the early failure counts as the first try"
        )
        try expectEqual(await store.failures(), [], "a retried chunk records no failure")
    }

    private static func currentChunkFailureStopsTheAheadChunk() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let secondStarted = Gate()
        let stopped = IntegerRecorder()
        let store = TestCheckpointStore()
        do {
            _ = try await runLookAhead(fixture, store: store) { index in
                if index == 0 {
                    try await secondStarted.wait()
                    throw CloudTranscriptionHTTPFailure(statusCode: 400)
                }
                await secondStarted.open()
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch {
                    await stopped.append(index)
                    throw error
                }
                return "late"
            }
            throw TestFailure("a failed first chunk must fail the job")
        } catch let error as CloudTranscriptionHTTPFailure {
            try expectEqual(error.statusCode, 400, "the first chunk's error")
        }
        try expectEqual(await stopped.values(), [1], "the early request is stopped before returning")
        try expectEqual(await store.savedChunks(), 0, "nothing saved")
        try expectEqual(await store.failures(), [.invalidRequest], "one failure recorded")
    }

    private static func aheadChunkTerminalFailureKeepsEarlierChunks() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let secondFailed = Gate()
        let events = EventRecorder()
        let store = TestCheckpointStore(events: events)
        do {
            _ = try await runLookAhead(fixture, store: store) { index in
                if index == 0 { try await secondFailed.wait() }
                if index == 1 {
                    await secondFailed.open()
                    throw CloudTranscriptionHTTPFailure(statusCode: 400)
                }
                return "zero"
            }
            throw TestFailure("a failed second chunk must fail the job")
        } catch is CloudTranscriptionHTTPFailure {}
        try expectEqual(
            await events.values(), ["save:1", "failure:invalidRequest"],
            "the first chunk is saved before the second one's failure"
        )
    }

    private static func cancellingStopsBothRequests() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let bothStarted = CountGate(2)
        let stopped = IntegerRecorder()
        let store = TestCheckpointStore()
        let job = Task {
            try await runLookAhead(fixture, store: store) { index in
                await bothStarted.arrive()
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch {
                    await stopped.append(index)
                    throw error
                }
                return "late"
            }
        }
        await bothStarted.wait()
        job.cancel()
        do {
            _ = try await job.value
            throw TestFailure("a cancelled job must throw")
        } catch is CancellationError {}
        try expectEqual(await stopped.values().sorted(), [0, 1], "both requests stop")
        try expectEqual(await store.savedChunks(), 0, "nothing saved")
        let left = (try? FileManager.default.subpathsOfDirectory(atPath: fixture.temporaryRoot.path)) ?? []
        try expectEqual(left.filter { $0.hasSuffix(".wav") }, [], "no chunk file is left")
    }

    private static func resumingWithLookAheadSkipsSavedChunks() async throws {
        let fixture = try makeCoordinatorFixture()
        defer { fixture.cleanup() }
        let requests = IntegerRecorder()
        let lastStarted = Gate()
        let store = TestCheckpointStore(checkpoint: CloudTranscriptionCheckpoint(
            identity: fixture.identity,
            completedRawTranscripts: ["zero"]
        ))
        let result = try await runLookAhead(fixture, store: store) { index in
            await requests.append(index)
            // The first chunk left waits for the one after it.
            if index == 1 { try await lastStarted.wait() }
            if index == 2 { await lastStarted.open() }
            return ["zero", "one", "two"][index]
        }
        try expectEqual(result, "zero one two", "resumed text")
        try expectEqual(await requests.values().sorted(), [1, 2], "a saved chunk isn't asked again")
    }

    private static func makeCore(
        temporaryRoot: URL,
        requestsNextChunkAhead: Bool = false,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }
    ) -> CloudTranscriptionCore {
        makeCore(
            materializer: CloudTranscriptionChunkMaterializer(
                temporaryRoot: temporaryRoot,
                copyBufferByteCount: 3
            ),
            requestsNextChunkAhead: requestsNextChunkAhead,
            sleep: sleep
        )
    }

    private static func makeCore(
        materializer: CloudTranscriptionChunkMaterializer,
        requestsNextChunkAhead: Bool = false,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in }
    ) -> CloudTranscriptionCore {
        CloudTranscriptionCore(
            configuration: CloudTranscriptionConfiguration(
                model: "whisper-large-v3",
                language: "en",
                responseFormat: "verbose_json",
                encodedUploadCeilingBytes: 1_000_000,
                minimumAttemptTimeoutSeconds: 20,
                maximumAttemptTimeoutSeconds: 300,
                requestsNextChunkAhead: requestsNextChunkAhead
            ),
            materializer: materializer,
            retryPolicy: CloudTranscriptionRetryPolicy(
                maximumAttempts: 3,
                jitter: { _ in 0 }
            ),
            sleep: sleep
        )
    }

    private static func makeCoordinatorFixture() throws -> CoordinatorFixture {
        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        var sourceData = try CanonicalPCM16WAV.header(dataByteCount: 12)
        for sample in [Int16(1), 1, 2, 2, 3, 3] {
            let bits = UInt16(bitPattern: sample)
            sourceData.append(UInt8(bits & 0xff))
            sourceData.append(UInt8((bits >> 8) & 0xff))
        }
        try sourceData.write(to: sourceURL, options: .atomic)
        let sourceLayout = try CanonicalPCM16WAV.validateFile(at: sourceURL)
        let sourceIdentity = try CloudTranscriptionSourceIdentityBuilder.make(
            fileURL: sourceURL,
            layout: sourceLayout,
            readBufferByteCount: 3
        )
        let multipart = CloudTranscriptionMultipartLayout(
            model: "whisper-large-v3",
            responseFormat: "verbose_json",
            language: "en",
            boundaryByteCount: 36
        )
        let chunks = try (0..<3).map { index in
            CloudTranscriptionChunk(
                index: index,
                startFrame: UInt64(index * 2),
                endFrame: UInt64(index * 2 + 2),
                estimatedEncodedByteCount: try multipart.encodedByteCount(
                    audioDataByteCount: CanonicalPCM16WAV.headerByteCount + 4,
                    fileName: CloudTranscriptionChunkPlanner.uploadFileName,
                    contentType: "audio/wav"
                )
            )
        }
        let plan = CloudTranscriptionChunkPlan(
            algorithmVersion: CloudTranscriptionChunkPlan.currentAlgorithmVersion,
            encodedUploadCeilingBytes: 1_000_000,
            sourceFrameCount: 6,
            chunks: chunks,
            planID: "plan"
        )
        let identity = CloudTranscriptionJobIdentity(
            providerID: "provider",
            model: "whisper-large-v3",
            language: "en",
            responseFormat: "verbose_json",
            source: sourceIdentity,
            planID: plan.planID
        )
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        return CoordinatorFixture(
            sourceURL: sourceURL,
            sourceLayout: sourceLayout,
            sourceIdentity: sourceIdentity,
            multipart: multipart,
            plan: plan,
            identity: identity,
            temporaryRoot: temporaryRoot
        )
    }

    private static func makeLocalCore(temporaryRoot: URL, frameCount: Int = 8) -> CloudTranscriptionCore {
        CloudTranscriptionCore(
            configuration: CloudTranscriptionConfiguration(
                model: "gemma-4-e4b-it",
                language: nil,
                responseFormat: "chat-completions-input-audio",
                encodedUploadCeilingBytes: CanonicalPCM16WAV.headerByteCount + UInt64(frameCount * 2),
                minimumAttemptTimeoutSeconds: 120,
                maximumAttemptTimeoutSeconds: 120
            ),
            materializer: CloudTranscriptionChunkMaterializer(
                temporaryRoot: temporaryRoot,
                copyBufferByteCount: max(3, frameCount)
            ),
            retryPolicy: CloudTranscriptionRetryPolicy(maximumAttempts: 3, jitter: { _ in 0 }),
            sleep: { _ in }
        )
    }

    private static func makeSplitFixture(frameCount: Int) throws -> CoordinatorFixture {
        let sourceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        var data = try CanonicalPCM16WAV.header(dataByteCount: UInt32(frameCount * 2))
        for _ in 0..<frameCount { data.append(contentsOf: [1, 0]) }
        try data.write(to: sourceURL, options: .atomic)
        let layout = try CanonicalPCM16WAV.validateFile(at: sourceURL)
        let identity = try CloudTranscriptionSourceIdentityBuilder.make(
            fileURL: sourceURL,
            layout: layout,
            readBufferByteCount: max(3, frameCount)
        )
        let chunk = CloudTranscriptionChunk(
            index: 0,
            startFrame: 0,
            endFrame: UInt64(frameCount),
            estimatedEncodedByteCount: try TranscriptionChunkSizing.rawWAV
                .encodedByteCount(frameCount: UInt64(frameCount))
        )
        let plan = CloudTranscriptionChunkPlan(
            algorithmVersion: CloudTranscriptionChunkPlan.currentAlgorithmVersion,
            encodedUploadCeilingBytes: CanonicalPCM16WAV.headerByteCount + UInt64(frameCount * 2),
            sourceFrameCount: UInt64(frameCount),
            chunks: [chunk],
            planID: "local-plan",
            sizing: .rawWAV,
            silenceSearchFrameCount: 320_000
        )
        return CoordinatorFixture(
            sourceURL: sourceURL,
            sourceLayout: layout,
            sourceIdentity: identity,
            multipart: CloudTranscriptionMultipartLayout(
                model: "unused", responseFormat: "unused", language: nil
            ),
            plan: plan,
            identity: CloudTranscriptionJobIdentity(
                providerID: "local-ai:digest",
                model: "gemma-4-e4b-it",
                language: nil,
                responseFormat: "chat-completions-input-audio",
                source: identity,
                planID: plan.planID
            ),
            temporaryRoot: FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
        )
    }

    private static func frameCount(of url: URL) throws -> Int {
        Int(try CanonicalPCM16WAV.validateFile(at: url).frameCount)
    }

    private static func chunkIndex(from url: URL) throws -> Int {
        let layout = try CanonicalPCM16WAV.validateFile(at: url)
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: layout.dataOffset)
        let bytes = try handle.read(upToCount: 2) ?? Data()
        guard bytes.count == 2 else { throw TestFailure("missing chunk marker") }
        let marker = Int(Int16(bitPattern: UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)))
        return marker - 1
    }

    private static func makePolicy() -> CloudTranscriptionRetryPolicy {
        CloudTranscriptionRetryPolicy(
            maximumAttempts: 3,
            jitter: { _ in 0.25 }
        )
    }

    private static func expectEqual<T: Equatable>(
        _ actual: T,
        _ expected: T,
        _ label: String
    ) throws {
        guard actual == expected else {
            throw TestFailure("\(label): expected \(expected), got \(actual)")
        }
    }
}

private struct CoordinatorFixture {
    let sourceURL: URL
    let sourceLayout: CanonicalPCM16WAVLayout
    let sourceIdentity: CloudTranscriptionSourceIdentity
    let multipart: CloudTranscriptionMultipartLayout
    let plan: CloudTranscriptionChunkPlan
    let identity: CloudTranscriptionJobIdentity
    let temporaryRoot: URL

    func cleanup() {
        try? FileManager.default.removeItem(at: sourceURL)
        try? FileManager.default.removeItem(at: temporaryRoot)
    }
}

private actor EventRecorder {
    private var recorded: [String] = []

    func append(_ value: String) {
        recorded.append(value)
    }

    func values() -> [String] {
        recorded
    }
}

/// Waits until someone opens it; a test that would hang fails after 10 s.
private actor Gate {
    private var isOpen = false
    func open() { isOpen = true }
    func wait() async throws {
        for _ in 0..<2_000 {
            if isOpen { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        throw TestFailure("the other chunk never ran beside this one")
    }
}

private actor CountGate {
    private let needed: Int
    private var arrived = 0
    init(_ needed: Int) { self.needed = needed }
    func arrive() { arrived += 1 }
    func wait() async {
        for _ in 0..<2_000 where arrived < needed {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}

private actor RunningCounter {
    private var now = 0
    private(set) var most = 0
    func start() { now += 1; most = max(most, now) }
    func stop() { now -= 1 }
}

private actor AttemptCounter {
    private var count = 0
    func next() -> Int { count += 1; return count }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CloudTranscriptionProgress] = []
    func append(_ value: CloudTranscriptionProgress) {
        lock.lock(); stored.append(value); lock.unlock()
    }
    func values() -> [CloudTranscriptionProgress] {
        lock.lock(); defer { lock.unlock() }; return stored
    }
}

private actor IntegerRecorder {
    private var recorded: [Int] = []

    func append(_ value: Int) {
        recorded.append(value)
    }

    func values() -> [Int] {
        recorded
    }
}

private actor DoubleRecorder {
    private var recorded: [Double] = []

    func append(_ value: Double) {
        recorded.append(value)
    }

    func values() -> [Double] {
        recorded
    }
}

private actor AttemptRecorder {
    private var attempts: [Int: Int] = [:]

    func next(for index: Int) -> Int {
        let next = (attempts[index] ?? 0) + 1
        attempts[index] = next
        return next
    }
}

private enum TestStoreError: Error {
    case saveFailed
}

private enum TestMaterializationError: Error {
    case closeFailed
}

private actor TestCheckpointStore: CloudTranscriptionCheckpointStore {
    private var checkpoint: CloudTranscriptionCheckpoint?
    private var savedCount = 0
    private let failingSaveNumber: Int?
    private let events: EventRecorder?
    private var recordedFailures: [CloudTranscriptionFailureCategory] = []

    init(
        checkpoint: CloudTranscriptionCheckpoint? = nil,
        failingSaveNumber: Int? = nil,
        events: EventRecorder? = nil
    ) {
        self.checkpoint = checkpoint
        self.failingSaveNumber = failingSaveNumber
        self.events = events
    }

    func loadCompatible(
        identity: CloudTranscriptionJobIdentity
    ) async throws -> CloudTranscriptionCheckpoint? {
        guard checkpoint?.identity == identity else { return nil }
        return checkpoint
    }

    func save(_ checkpoint: CloudTranscriptionCheckpoint) async throws {
        savedCount += 1
        if savedCount == failingSaveNumber {
            throw TestStoreError.saveFailed
        }
        self.checkpoint = checkpoint
        await events?.append("save:\(checkpoint.completedRawTranscripts.count)")
    }

    func recordFailure(
        category: CloudTranscriptionFailureCategory
    ) async throws {
        recordedFailures.append(category)
        await events?.append("failure:\(category.rawValue)")
    }

    func savedChunks() -> Int {
        checkpoint?.completedRawTranscripts.count ?? 0
    }

    func failures() -> [CloudTranscriptionFailureCategory] {
        recordedFailures
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
