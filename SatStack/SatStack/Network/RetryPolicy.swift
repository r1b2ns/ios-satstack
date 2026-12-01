import Foundation

/// When, and after how long, `NetworkManager` tries a failed request again.
///
/// Only idempotent `GET` requests are retried, and only after transient failures:
/// a timeout, a lost connection, a 5xx response, or 429 (Too Many Requests).
/// `POST`, `DELETE` and every other method are never retried.
///
/// Delays grow exponentially from `baseDelay`, are capped at `maxDelay`, and are
/// scaled by a random jitter factor so clients do not retry in lockstep. A 429
/// `Retry-After` value is honored when it is no longer than `maxRetryAfter`; a longer
/// one is not retried, so the caller gets the error at once instead of waiting.
struct RetryPolicy: Sendable {

    /// Total attempts, the first one included. `1` disables retries.
    var maxAttempts: Int

    /// Delay before the first retry; it doubles on every following retry.
    var baseDelay: Duration

    /// Upper bound of a backoff delay, before jitter.
    var maxDelay: Duration

    /// Longest 429 `Retry-After` that is honored.
    var maxRetryAfter: Duration

    /// Returns a random value in `0...1`; the delay is scaled into `0.5...1.0` of itself.
    var jitter: @Sendable () -> Double

    /// Waits for the given duration. Injected so tests run without real delays.
    var sleep: @Sendable (Duration) async throws -> Void

    init(
        maxAttempts: Int = 3,
        baseDelay: Duration = .milliseconds(500),
        maxDelay: Duration = .seconds(8),
        maxRetryAfter: Duration = .seconds(30),
        jitter: @escaping @Sendable () -> Double = { Double.random(in: 0...1) },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.maxAttempts = maxAttempts
        self.baseDelay = baseDelay
        self.maxDelay = maxDelay
        self.maxRetryAfter = maxRetryAfter
        self.jitter = jitter
        self.sleep = sleep
    }

    /// Up to 3 attempts, backing off from 0.5 s to at most 8 s; `Retry-After` up to 30 s.
    static let `default` = RetryPolicy()

    /// A single attempt: nothing is retried.
    static let none = RetryPolicy(maxAttempts: 1)

    // MARK: - Decision

    /// How long to wait before retrying a `method` request that failed with `error`
    /// on attempt number `attempt` (1-based), or `nil` when it must not be retried.
    ///
    /// - Parameter retryAfter: The response's parsed `Retry-After` value, if any.
    func delay(
        beforeRetrying method: HTTPMethod,
        after error: HTTPError,
        attempt: Int,
        retryAfter: Duration?
    ) -> Duration? {
        guard method == .get, attempt < maxAttempts else { return nil }

        if case .tooManyRequests = error {
            guard let retryAfter else { return backoff(attempt: attempt) }
            return retryAfter <= maxRetryAfter ? retryAfter : nil
        }

        return Self.isTransient(error) ? backoff(attempt: attempt) : nil
    }

    /// Exponential backoff with jitter: `baseDelay × 2^(attempt − 1)`, capped at
    /// `maxDelay`, then scaled by a factor in `0.5...1.0`.
    func backoff(attempt: Int) -> Duration {
        let exponent = min(max(attempt - 1, 0), 20)
        let capped = min(baseDelay * (1 << exponent), maxDelay)
        let factor = 0.5 + 0.5 * min(max(jitter(), 0), 1)
        return capped * factor
    }

    /// Failures that may succeed on a later attempt: timeouts, a lost connection and 5xx.
    static func isTransient(_ error: HTTPError) -> Bool {
        switch error {
        case .networkError(let underlying):
            guard let urlError = underlying as? URLError else { return false }
            return urlError.code == .timedOut || urlError.code == .networkConnectionLost
        case .internalServerError, .badGateway, .serviceUnavailable, .gatewayTimeout:
            return true
        case .unknown(let statusCode):
            return (500...599).contains(statusCode)
        default:
            return false
        }
    }

    // MARK: - Retry-After

    /// Parses a `Retry-After` header value: either a number of seconds or an HTTP date.
    static func retryAfter(from value: String?, now: Date = .now) -> Duration? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }

        if let seconds = Int(value) {
            return .seconds(max(seconds, 0))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }
        return .seconds(max(date.timeIntervalSince(now), 0))
    }
}
