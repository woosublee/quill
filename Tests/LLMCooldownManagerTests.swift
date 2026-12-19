import Foundation
import QuillProviderCore

@main
struct LLMCooldownManagerTests {
    static func main() async {
        testIdentityNormalizesProviderAndModel()
        testRateLimitHeaderParsing()
        testNonExhaustedDailyHeaderUsesRetryAfter()
        testRetryAndTokenDurationUnits()
        testMalformedDurationsUseSafeFallback()
        testHugeDurationsAreCapped()
        await testHugeCooldownsEnd()
        testStorageKeyIsStableAndProviderScoped()
        await testProviderIsolationAndExpiration()
        await testDailyCooldownPersists()
        await testEffectivePrimaryUsesAvailableFallback()
        await testEffectivePrimaryRejectsCoolingRetryCandidate()
        print("LLMCooldownManagerTests passed")
    }

    private static func testIdentityNormalizesProviderAndModel() {
        let first = LLMCooldownIdentity(baseURL: " HTTPS://API.EXAMPLE.COM/openai/v1/ ", model: " Model-A ")
        let second = LLMCooldownIdentity(baseURL: "https://api.example.com/openai/v1", model: "model-a")
        let otherProvider = LLMCooldownIdentity(baseURL: "https://other.example.com/openai/v1", model: "model-a")

        assert(first == second)
        assert(first != otherProvider)
    }

    private static func testRateLimitHeaderParsing() {
        let url = URL(string: "https://api.example.com")!
        let retryAfter = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: nil,
            headerFields: ["Retry-After": "7.5"]
        )!
        let daily = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: nil,
            headerFields: [
                "x-ratelimit-remaining-requests": "0",
                "x-ratelimit-reset-requests": "1h2m3.5s",
                "Retry-After": "2"
            ]
        )!
        let malformed = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: nil,
            headerFields: ["Retry-After": "not-a-duration"]
        )!

        assert(LLMCooldownManager.rateLimitCooldown(from: retryAfter).seconds == 7.5)
        let dailyCooldown = LLMCooldownManager.rateLimitCooldown(from: daily)
        assert(dailyCooldown.seconds == 3723.5)
        assert(dailyCooldown.isDaily)
        assert(LLMCooldownManager.rateLimitCooldown(from: malformed).seconds == 60)
    }

    private static func testNonExhaustedDailyHeaderUsesRetryAfter() {
        let response = HTTPURLResponse(
            url: URL(string: "https://api.example.com")!,
            statusCode: 429,
            httpVersion: nil,
            headerFields: [
                "x-ratelimit-remaining-requests": "1",
                "x-ratelimit-reset-requests": "1h",
                "Retry-After": "7.66",
            ]
        )!

        let cooldown = LLMCooldownManager.rateLimitCooldown(from: response)
        assert(abs(cooldown.seconds - 7.66) < 0.0001)
        assert(!cooldown.isDaily)
    }

    private static func testRetryAndTokenDurationUnits() {
        let url = URL(string: "https://api.example.com")!
        let milliseconds = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: nil,
            headerFields: ["Retry-After": "120ms"]
        )!
        let tokenReset = HTTPURLResponse(
            url: url,
            statusCode: 429,
            httpVersion: nil,
            headerFields: ["x-ratelimit-reset-tokens": "8.25s"]
        )!

        assert(abs(LLMCooldownManager.rateLimitCooldown(from: milliseconds).seconds - 0.12) < 0.0001)
        assert(abs(LLMCooldownManager.rateLimitCooldown(from: tokenReset).seconds - 8.25) < 0.0001)
    }

    private static func testMalformedDurationsUseSafeFallback() {
        let url = URL(string: "https://api.example.com")!
        for invalid in ["-3", "nan", "inf", "1d", "1h30", ""] {
            let response = HTTPURLResponse(
                url: url,
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": invalid]
            )!
            let cooldown = LLMCooldownManager.rateLimitCooldown(from: response)
            assert(cooldown.seconds == 60)
            assert(!cooldown.isDaily)
        }
    }

    /// Upstream PR 375: a day is the longest a model is left alone.
    private static func testHugeDurationsAreCapped() {
        let url = URL(string: "https://api.example.com")!
        let day = LLMCooldownManager.maximumCooldownSeconds
        for (headers, isDaily) in [
            (["Retry-After": "1e300"], false),
            (["Retry-After": "9999999h"], false),
            (["Retry-After": "Fri, 31 Dec 9999 23:59:59 GMT"], false),
            (["x-ratelimit-reset-tokens": "1e300"], false),
            (["x-ratelimit-remaining-requests": "0", "x-ratelimit-reset-requests": "1e300"], true),
        ] {
            let response = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: headers)!
            let cooldown = LLMCooldownManager.rateLimitCooldown(from: response)
            assert(cooldown.seconds == day, "\(headers) gave \(cooldown.seconds)")
            assert(cooldown.isDaily == isDaily)
        }
    }

    /// A huge cooldown ends after a day, and one saved before the cap ends now.
    private static func testHugeCooldownsEnd() async {
        let suiteName = "LLMCooldownManagerTests.huge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let manager = LLMCooldownManager(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let model = LLMCooldownIdentity(baseURL: "https://api.example.com", model: "huge")
        await manager.setCooldown(model, retryAfterSeconds: 1e300, persist: true, now: now)
        let during = await manager.isInCooldown(model, now: now.addingTimeInterval(86_399))
        let after = await manager.isInCooldown(model, now: now.addingTimeInterval(86_401))
        assert(during && !after)

        let old = LLMCooldownIdentity(baseURL: "https://api.example.com", model: "old")
        defaults.set(1e300, forKey: old.storageKey)
        let stillBlocked = await manager.isInCooldown(old, now: now)
        assert(!stillBlocked)
        assert(defaults.object(forKey: old.storageKey) == nil)
    }

    private static func testStorageKeyIsStableAndProviderScoped() {
        let first = LLMCooldownIdentity(baseURL: " HTTPS://API.EXAMPLE.COM/v1/ ", model: " Model-A ")
        let equivalent = LLMCooldownIdentity(baseURL: "https://api.example.com/v1", model: "model-a")
        let otherProvider = LLMCooldownIdentity(baseURL: "https://other.example.com/v1", model: "model-a")

        assert(first.storageKey == equivalent.storageKey)
        assert(first.storageKey != otherProvider.storageKey)
    }

    private static func testProviderIsolationAndExpiration() async {
        let defaults = isolatedDefaults()
        let manager = LLMCooldownManager(defaults: defaults)
        let now = Date(timeIntervalSince1970: 1_000)
        let first = LLMCooldownIdentity(baseURL: "https://first.example.com/v1", model: "shared-model")
        let second = LLMCooldownIdentity(baseURL: "https://second.example.com/v1", model: "shared-model")

        await manager.setCooldown(first, retryAfterSeconds: 30, now: now)

        let firstIsCooling = await manager.isInCooldown(first, now: now.addingTimeInterval(10))
        let secondIsCooling = await manager.isInCooldown(second, now: now.addingTimeInterval(10))
        let firstExpired = await manager.isInCooldown(first, now: now.addingTimeInterval(31))
        assert(firstIsCooling)
        assert(!secondIsCooling)
        assert(!firstExpired)
    }

    private static func testDailyCooldownPersists() async {
        let defaults = isolatedDefaults()
        let now = Date(timeIntervalSince1970: 2_000)
        let identity = LLMCooldownIdentity(baseURL: "https://api.example.com/v1", model: "daily-model")
        let firstManager = LLMCooldownManager(defaults: defaults)

        await firstManager.setCooldown(identity, retryAfterSeconds: 7_200, persist: true, now: now)

        let secondManager = LLMCooldownManager(defaults: defaults)
        let persisted = await secondManager.isInCooldown(identity, now: now.addingTimeInterval(60))
        let expired = await secondManager.isInCooldown(identity, now: now.addingTimeInterval(7_201))
        assert(persisted)
        assert(!expired)
    }

    private static func testEffectivePrimaryUsesAvailableFallback() async {
        let defaults = isolatedDefaults()
        let manager = LLMCooldownManager(defaults: defaults)
        let now = Date(timeIntervalSince1970: 3_000)
        let baseURL = "https://api.example.com/v1"

        await manager.setCooldown(
            LLMCooldownIdentity(baseURL: baseURL, model: "primary"),
            retryAfterSeconds: 60,
            now: now
        )

        let fallback = await manager.effectivePrimary(baseURL: baseURL, primary: "primary", fallback: "fallback", now: now)
        assert(fallback == "fallback")

        await manager.setCooldown(
            LLMCooldownIdentity(baseURL: baseURL, model: "fallback"),
            retryAfterSeconds: 60,
            now: now
        )

        let unavailable = await manager.effectivePrimary(baseURL: baseURL, primary: "primary", fallback: "fallback", now: now)
        assert(unavailable == nil)
    }

    private static func testEffectivePrimaryRejectsCoolingRetryCandidate() async {
        let defaults = isolatedDefaults()
        let manager = LLMCooldownManager(defaults: defaults)
        let now = Date(timeIntervalSince1970: 4_000)
        let baseURL = "https://api.example.com/v1"
        let retryIdentity = LLMCooldownIdentity(baseURL: baseURL, model: "fallback")

        await manager.setCooldown(retryIdentity, retryAfterSeconds: 60, now: now)

        let unavailable = await manager.effectivePrimary(
            baseURL: baseURL,
            primary: "fallback",
            fallback: nil,
            now: now
        )
        assert(unavailable == nil)
    }

    private static func isolatedDefaults() -> UserDefaults {
        let suiteName = "LLMCooldownManagerTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }
}
