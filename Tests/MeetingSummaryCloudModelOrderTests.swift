import Foundation
import QuillSummaryGenerationCore

/// The order a cloud summary tries its models in, and which failures reach
/// the fallback, shared by both apps.
@main
struct MeetingSummaryCloudModelOrderTests {
    static func main() async throws {
        try testWhichFailuresFallBack()
        try await testChosenModelAnswersFirst()
        try await testRestingModelsAreSkipped()
        try await testEligibleFailureTriesTheFallback()
        try await testOtherFailuresAreReported()
        try await testChosenModelsErrorIsReportedWhenBothFail()
        try await testAppCanHoldTheFallbackBack()
        try await testCancellationIsNeverReplaced()
        print("MeetingSummaryCloudModelOrderTests passed")
    }

    private static let serverError = MeetingSummaryError.requestFailed(
        statusCode: 503, providerCode: nil, modelID: "primary"
    )

    private static func testWhichFailuresFallBack() throws {
        // Cloud to cloud, cloud to local, local to cloud.
        for (error, cloudToCloud, cloudToLocal, localToCloud) in [
            (.rateLimited(model: "m", retryAfter: 1), true, true, false),
            (.allModelsCoolingDown, true, true, false),
            (.invalidResponse(.responseEnvelope), true, true, true),
            (.invalidResponse(.jsonSchema), true, true, true),
            (.invalidResponse(.outputTruncated), true, true, true),
            (.invalidResponse(.contextBudget), false, false, false),
            (.invalidResponse(.mergeBudget), false, false, false),
            (.outputRejected(.languageMismatch), true, true, true),
            (.emptyOutput(), true, true, true),
            (.requestTimedOut(120), false, true, true),
            (.requestFailed(statusCode: 0, providerCode: nil), false, true, true),
            (.requestFailed(statusCode: 401, providerCode: nil), false, false, false),
            (.requestFailed(statusCode: 499, providerCode: nil), false, false, false),
            (.requestFailed(statusCode: 500, providerCode: nil), true, true, true),
            (.requestFailed(statusCode: 599, providerCode: nil), true, true, true),
            (.invalidInput, false, false, false),
            (.sourceChanged, false, false, false)
        ] as [(MeetingSummaryError, Bool, Bool, Bool)] {
            for (fromLocal, toLocal, expected) in [
                (false, false, cloudToCloud), (false, true, cloudToLocal), (true, false, localToCloud)
            ] {
                try expect(
                    MeetingSummaryFallbackPolicy.shouldFallBack(
                        after: error, fromLocal: fromLocal, toLocal: toLocal
                    ) == expected,
                    "\(error), from local \(fromLocal), to local \(toLocal)"
                )
            }
        }
    }

    private static func testChosenModelAnswersFirst() async throws {
        let run = await attempt(replies: [:])
        try expect(run == Run(asked: ["primary"], result: "primary"), "the chosen model answers")
    }

    private static func testRestingModelsAreSkipped() async throws {
        let fallbackOnly = await attempt(resting: ["primary"], replies: [:])
        try expect(fallbackOnly == Run(asked: ["fallback"], result: "fallback"), "the fallback runs in its place")

        let fallbackError = MeetingSummaryError.emptyOutput(modelID: "fallback")
        let failed = await attempt(resting: ["primary"], replies: ["fallback": fallbackError])
        try expect(
            failed == Run(asked: ["fallback"], result: "\(fallbackError)"),
            "only the fallback ran, so its own error is reported"
        )

        for (resting, fallback) in [(["primary", "fallback"], "fallback"), (["primary"], nil)]
            as [(Set<String>, String?)] {
            let none = await attempt(fallback: fallback, resting: resting, replies: [:])
            try expect(
                none == Run(asked: [], result: "\(MeetingSummaryError.allModelsCoolingDown)"),
                "no model left"
            )
        }
    }

    private static func testEligibleFailureTriesTheFallback() async throws {
        for error in [
            serverError,
            .rateLimited(model: "primary", retryAfter: 1),
            .invalidResponse(.jsonSchema, modelID: "primary")
        ] as [MeetingSummaryError] {
            let run = await attempt(replies: ["primary": error])
            try expect(run == Run(asked: ["primary", "fallback"], result: "fallback"), "after \(error)")
        }
        let alone = await attempt(fallback: nil, replies: ["primary": serverError])
        try expect(alone == Run(asked: ["primary"], result: "\(serverError)"), "without a fallback")
    }

    private static func testOtherFailuresAreReported() async throws {
        for error in [
            MeetingSummaryError.requestTimedOut(120, modelID: "primary"),
            MeetingSummaryError.requestFailed(statusCode: 0, providerCode: nil, modelID: "primary"),
            SyntheticError()
        ] as [any Error & Sendable] {
            let run = await attempt(replies: ["primary": error])
            try expect(run == Run(asked: ["primary"], result: "\(error)"), "\(error) isn't tried again")
        }
    }

    private static func testChosenModelsErrorIsReportedWhenBothFail() async throws {
        for error in [
            MeetingSummaryError.emptyOutput(modelID: "fallback"),
            SyntheticError()
        ] as [any Error & Sendable] {
            let run = await attempt(replies: ["primary": serverError, "fallback": error])
            try expect(run == Run(asked: ["primary", "fallback"], result: "\(serverError)"), "not \(error)")
        }
    }

    private static func testAppCanHoldTheFallbackBack() async throws {
        let held = await attempt(mayTryFallback: false, replies: ["primary": serverError])
        try expect(held == Run(asked: ["primary"], result: "\(serverError)"), "the fallback isn't asked")

        let resting = await attempt(resting: ["fallback"], replies: ["primary": serverError])
        try expect(
            resting == Run(asked: ["primary", "fallback"], result: "fallback"),
            "a resting fallback is asked unless the app says no"
        )
        let replaced = await attempt(resting: ["primary"], mayTryFallback: false, replies: [:])
        try expect(replaced.asked == ["fallback"], "a resting chosen model doesn't ask the app")
    }

    private static func testCancellationIsNeverReplaced() async throws {
        for error in [CancellationError(), URLError(.cancelled)] as [any Error & Sendable] {
            let first = await attempt(replies: ["primary": error])
            try expect(first == Run(asked: ["primary"], result: "\(error)"), "the chosen model was cancelled")
            let second = await attempt(replies: ["primary": serverError, "fallback": error])
            try expect(second == Run(asked: ["primary", "fallback"], result: "\(error)"), "the fallback was cancelled")
        }
    }

    // MARK: - Helpers

    private struct SyntheticError: Error {}

    private struct Run: Equatable {
        /// The models asked, in order.
        let asked: [String]
        /// The model that answered, or the error thrown.
        let result: String
    }

    private actor Asked {
        private(set) var models: [String] = []
        func add(_ model: String) { models.append(model) }
    }

    /// Runs the order with models that answer with their own name, or throw
    /// what `replies` holds for them.
    private static func attempt(
        fallback: String? = "fallback",
        resting: Set<String> = [],
        mayTryFallback: Bool = true,
        replies: [String: any Error & Sendable]
    ) async -> Run {
        let asked = Asked()
        let order = MeetingSummaryCloudModelOrder(
            primary: "primary",
            fallback: fallback,
            isResting: { resting.contains($0) },
            mayTryFallback: { _ in mayTryFallback }
        )
        do {
            let answer: String = try await order.run { model in
                await asked.add(model)
                if let error = replies[model] { throw error }
                return model
            }
            return Run(asked: await asked.models, result: answer)
        } catch {
            return Run(asked: await asked.models, result: "\(error)")
        }
    }

    private static func expect(_ condition: Bool, _ label: String) throws {
        guard condition else { throw TestFailure(description: label) }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String
}
