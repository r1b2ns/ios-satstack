import XCTest
@testable import SatStack

/// Covers `NetworkManager`'s retry of transient failures and its 429 handling.
final class NetworkManagerRetryTests: XCTestCase {

    // MARK: - Doubles

    /// What the stubbed server answers on each attempt, in order.
    private enum Reply {
        case status(Int, headers: [String: String] = [:], body: Data = Data())
        case failure(URLError.Code)
    }

    /// Serves `replies` in order (the last one repeats) and counts the requests.
    private final class Server {
        private let lock = NSLock()
        private var replies: [Reply]
        private var _requests: [URLRequest] = []

        init(_ replies: [Reply]) { self.replies = replies }

        var requestCount: Int { lock.withLock { _requests.count } }

        func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
            let reply: Reply = lock.withLock {
                _requests.append(request)
                return replies.count > 1 ? replies.removeFirst() : replies[0]
            }
            switch reply {
            case .status(let code, let headers, let body):
                let response = HTTPURLResponse(
                    url: request.url ?? URL(fileURLWithPath: "/"),
                    statusCode: code,
                    httpVersion: nil,
                    headerFields: headers
                )!
                return (response, body)
            case .failure(let code):
                throw URLError(code)
            }
        }
    }

    /// Records the delays the policy asked to wait instead of waiting.
    private final class SleepRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _delays: [Duration] = []
        var delays: [Duration] { lock.withLock { _delays } }
        func record(_ delay: Duration) { lock.withLock { _delays.append(delay) } }
    }

    private struct StubPostRequest: Requestable {
        typealias Response = EmptyResponse
        var baseURL = URL(string: "https://api.example.com")!
        var path = "/tx/watch"
        var method: HTTPMethod = .post
    }

    private struct StubDeleteRequest: Requestable {
        typealias Response = EmptyResponse
        var baseURL = URL(string: "https://api.example.com")!
        var path = "/items/1"
        var method: HTTPMethod = .delete
    }

    // MARK: - Setup

    private var recorder: SleepRecorder!

    override func setUp() {
        super.setUp()
        recorder = SleepRecorder()
    }

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        recorder = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT(
        _ replies: [Reply],
        maxAttempts: Int = 3,
        baseDelay: Duration = .milliseconds(500),
        maxDelay: Duration = .seconds(8),
        maxRetryAfter: Duration = .seconds(30)
    ) -> (NetworkManager, Server) {
        let server = Server(replies)
        MockURLProtocol.requestHandler = { try server.respond(to: $0) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let recorder = self.recorder!
        let policy = RetryPolicy(
            maxAttempts: maxAttempts,
            baseDelay: baseDelay,
            maxDelay: maxDelay,
            maxRetryAfter: maxRetryAfter,
            jitter: { 1 },
            sleep: { recorder.record($0) }
        )
        return (NetworkManager(session: URLSession(configuration: config), retryPolicy: policy), server)
    }

    private static let okBody = Data(#"{"id": 7}"#.utf8)

    // MARK: - Transient failures (GET)

    func test_get_retries5xx_thenSucceeds() async throws {
        let (sut, server) = makeSUT([.status(503), .status(500), .status(200, body: Self.okBody)])

        let response = try await sut.perform(StubRequest())

        XCTAssertEqual(response, StubResponse(id: 7))
        XCTAssertEqual(server.requestCount, 3)
        XCTAssertEqual(recorder.delays, [.milliseconds(500), .seconds(1)])
    }

    func test_get_retriesTimeout() async throws {
        let (sut, server) = makeSUT([.failure(.timedOut), .status(200, body: Self.okBody)])

        _ = try await sut.perform(StubRequest())

        XCTAssertEqual(server.requestCount, 2)
    }

    func test_get_retriesLostConnection() async throws {
        let (sut, server) = makeSUT([.failure(.networkConnectionLost), .status(200, body: Self.okBody)])

        _ = try await sut.perform(StubRequest())

        XCTAssertEqual(server.requestCount, 2)
    }

    func test_get_givesUpAfterMaxAttempts() async {
        let (sut, server) = makeSUT([.status(502)], maxAttempts: 3)

        await assertThrowsHTTPError(.badGateway) { _ = try await sut.perform(StubEmptyRequest()) }

        XCTAssertEqual(server.requestCount, 3)
        XCTAssertEqual(recorder.delays.count, 2)
    }

    func test_get_doesNotRetryClientErrors() async {
        let (sut, server) = makeSUT([.status(404)])

        await assertThrowsHTTPError(.notFound) { _ = try await sut.perform(StubEmptyRequest()) }

        XCTAssertEqual(server.requestCount, 1)
    }

    func test_get_doesNotRetryOfflineError() async {
        let (sut, server) = makeSUT([.failure(.notConnectedToInternet)])

        do {
            _ = try await sut.perform(StubEmptyRequest())
            XCTFail("Expected HTTPError.networkError")
        } catch HTTPError.networkError {
            // ✓
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(server.requestCount, 1)
    }

    // MARK: - Non-idempotent methods

    func test_post_isNeverRetried() async {
        let (sut, server) = makeSUT([.status(503), .status(200)])

        await assertThrowsHTTPError(.serviceUnavailable) { _ = try await sut.perform(StubPostRequest()) }

        XCTAssertEqual(server.requestCount, 1)
        XCTAssertTrue(recorder.delays.isEmpty)
    }

    func test_post_isNotRetriedAfterTimeout() async {
        let (sut, server) = makeSUT([.failure(.timedOut), .status(200)])

        do {
            _ = try await sut.perform(StubPostRequest())
            XCTFail("Expected HTTPError.networkError")
        } catch {
            // ✓
        }
        XCTAssertEqual(server.requestCount, 1)
    }

    func test_delete_isNeverRetried() async {
        let (sut, server) = makeSUT([.status(500), .status(200)])

        await assertThrowsHTTPError(.internalServerError) { _ = try await sut.perform(StubDeleteRequest()) }

        XCTAssertEqual(server.requestCount, 1)
    }

    // MARK: - 429 Too Many Requests

    func test_429_honorsRetryAfterSeconds() async throws {
        let (sut, server) = makeSUT([.status(429, headers: ["Retry-After": "7"]), .status(200, body: Self.okBody)])

        _ = try await sut.perform(StubRequest())

        XCTAssertEqual(server.requestCount, 2)
        XCTAssertEqual(recorder.delays, [.seconds(7)])
    }

    func test_429_withoutRetryAfter_backsOff() async throws {
        let (sut, server) = makeSUT([.status(429), .status(200, body: Self.okBody)])

        _ = try await sut.perform(StubRequest())

        XCTAssertEqual(server.requestCount, 2)
        XCTAssertEqual(recorder.delays, [.milliseconds(500)])
    }

    func test_429_retryAfterAboveCap_isNotRetried() async {
        let (sut, server) = makeSUT([.status(429, headers: ["Retry-After": "3600"])], maxRetryAfter: .seconds(30))

        await assertThrowsHTTPError(.tooManyRequests) { _ = try await sut.perform(StubEmptyRequest()) }

        XCTAssertEqual(server.requestCount, 1)
        XCTAssertTrue(recorder.delays.isEmpty)
    }

    func test_429_onPost_isNotRetried() async {
        let (sut, server) = makeSUT([.status(429, headers: ["Retry-After": "1"]), .status(200)])

        await assertThrowsHTTPError(.tooManyRequests) { _ = try await sut.perform(StubPostRequest()) }

        XCTAssertEqual(server.requestCount, 1)
    }

    // MARK: - RetryPolicy

    func test_backoff_growsExponentially_andIsCapped() {
        let policy = RetryPolicy(maxAttempts: 10, baseDelay: .seconds(1), maxDelay: .seconds(4), jitter: { 1 })

        XCTAssertEqual((1...5).map(policy.backoff(attempt:)), [.seconds(1), .seconds(2), .seconds(4), .seconds(4), .seconds(4)])
    }

    func test_backoff_jitterScalesTheDelayIntoItsUpperHalf() {
        let lowest = RetryPolicy(baseDelay: .seconds(2), jitter: { 0 })
        let middle = RetryPolicy(baseDelay: .seconds(2), jitter: { 0.5 })

        XCTAssertEqual(lowest.backoff(attempt: 1), .seconds(1))
        XCTAssertEqual(middle.backoff(attempt: 1), .milliseconds(1500))
    }

    func test_retryAfter_parsesSecondsAndHTTPDates() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2015-10-21T07:27:50Z"))

        XCTAssertEqual(RetryPolicy.retryAfter(from: "120"), .seconds(120))
        XCTAssertEqual(RetryPolicy.retryAfter(from: "Wed, 21 Oct 2015 07:28:00 GMT", now: now), .seconds(10))
        XCTAssertNil(RetryPolicy.retryAfter(from: "soon"))
        XCTAssertNil(RetryPolicy.retryAfter(from: nil))
    }
}
