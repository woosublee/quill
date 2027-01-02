import Foundation
import QuillAITextCore

/// Which summary failures are worth trying again on the fallback model
/// (#580). Each app first rules out cancellation and its own local runtime
/// errors, then asks this about a `MeetingSummaryError`.
public enum MeetingSummaryFallbackPolicy {
    /// A cloud model that is offline or timed out is retried only on a local
    /// fallback; a cloud fallback shares the same provider.
    public static func shouldFallBack(
        after error: MeetingSummaryError,
        fromLocal: Bool,
        toLocal: Bool
    ) -> Bool {
        let reachesAnotherHost = PostProcessingFallbackPolicy.shouldFallBackAfterNetworkFailure(
            fromLocal: fromLocal,
            toLocal: toLocal
        )
        switch error {
        case .rateLimited, .allModelsCoolingDown:
            return !fromLocal
        case .invalidResponse(let subtype, _):
            // A prompt that doesn't fit the budget won't fit the fallback.
            return subtype != .contextBudget && subtype != .mergeBudget
        case .outputRejected, .emptyOutput:
            return true
        case .requestTimedOut:
            return reachesAnotherHost
        case .requestFailed(let statusCode, _, _):
            // Status 0 is a transport failure such as a lost connection.
            return (statusCode == 0 && reachesAnotherHost)
                || PostProcessingFallbackPolicy.isServerError(statusCode: statusCode)
        case .invalidInput, .sourceChanged:
            return false
        }
    }
}

/// The order one cloud summary request tries its models in: the chosen model,
/// then a cloud fallback on the same provider.
public struct MeetingSummaryCloudModelOrder: Sendable {
    private let primary: String
    private let fallback: String?
    private let isResting: @Sendable (_ modelID: String) async -> Bool
    private let mayTryFallback: @Sendable (_ modelID: String) async -> Bool

    /// - Parameters:
    ///   - fallback: nil when there is none or it is the chosen model itself.
    ///   - isResting: whether a model is waiting out a rate limit.
    ///   - mayTryFallback: asked after the chosen model failed in a way the
    ///     fallback can help with. False reports that failure instead: the
    ///     Mac says so when the task was cancelled, the iPhone when the
    ///     fallback is resting.
    public init(
        primary: String,
        fallback: String?,
        isResting: @escaping @Sendable (_ modelID: String) async -> Bool,
        mayTryFallback: @escaping @Sendable (_ modelID: String) async -> Bool
    ) {
        self.primary = primary
        self.fallback = fallback
        self.isResting = isResting
        self.mayTryFallback = mayTryFallback
    }

    /// A resting chosen model is skipped, and the fallback runs in its place;
    /// with no model left it throws `allModelsCoolingDown`. When both models
    /// fail, the chosen model's error is thrown. A cancellation is always
    /// thrown as it came. `request` also checks the reply, so an unreadable
    /// draft goes to the fallback.
    public func run<Reply: Sendable>(
        _ request: @Sendable (_ modelID: String) async throws -> Reply
    ) async throws -> Reply {
        if await isResting(primary) {
            guard let fallback, await !isResting(fallback) else {
                throw MeetingSummaryError.allModelsCoolingDown
            }
            return try await request(fallback)
        }

        let primaryError: MeetingSummaryError
        do {
            return try await request(primary)
        } catch let error as MeetingSummaryError {
            primaryError = error
        }
        guard let fallback,
              MeetingSummaryFallbackPolicy.shouldFallBack(
                  after: primaryError,
                  fromLocal: false,
                  toLocal: false
              ),
              await mayTryFallback(fallback) else {
            throw primaryError
        }
        do {
            return try await request(fallback)
        } catch is MeetingSummaryError {
            throw primaryError
        } catch {
            throw Self.isCancellation(error) ? error : primaryError
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        Task.isCancelled
            || error is CancellationError
            || (error as? URLError)?.code == .cancelled
    }
}
