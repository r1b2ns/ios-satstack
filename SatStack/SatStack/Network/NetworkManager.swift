import Foundation

/// Executes HTTP/HTTPS requests and decodes responses.
///
/// Accepts any type conforming to `Requestable`. Response body decoding
/// is handled automatically into `R.Response`; use `EmptyResponse` when
/// the endpoint returns no body.
///
/// Transient failures of `GET` requests are retried according to `RetryPolicy`
/// (bounded exponential backoff with jitter, `Retry-After` on 429). Other methods
/// are never retried.
///
/// ```swift
/// let response = try await NetworkManager.shared.perform(MyRequest())
/// ```
final class NetworkManager: NetworkProtocol {

    // MARK: - Shared

    static let shared = NetworkManager()

    // MARK: - Dependencies

    private let session: URLSession
    private let decoder: JSONDecoder
    private let retryPolicy: RetryPolicy

    // MARK: - Init

    init(
        session: URLSession  = .shared,
        decoder: JSONDecoder = JSONDecoder(),
        retryPolicy: RetryPolicy = .default
    ) {
        self.session = session
        self.decoder = decoder
        self.retryPolicy = retryPolicy
    }

    // MARK: - Perform

    /// Executes `requestable`, validates the status code, and decodes the body as `R.Response`.
    ///
    /// - Throws: `HTTPError` on network failure, HTTP error status code, or decoding failure.
    func perform<R: Requestable>(_ requestable: R) async throws -> R.Response {

        // 1. Build the URLRequest
        let urlRequest: URLRequest
        do {
            urlRequest = try requestable.urlRequest()
        } catch let error as HTTPError {
            throw error
        } catch {
            throw HTTPError.invalidURL
        }

        // 2. Log the outgoing request
        PrintProtocol.log(urlRequest)

        // 3. Execute the request, retrying transient failures of idempotent requests
        let data = try await send(urlRequest, method: requestable.method)

        // 4. Decode the body
        // Endpoints with no body (e.g. 204 No Content) return empty data;
        // replace with `{}` so that `EmptyResponse` decodes without errors.
        do {
            let decodeData = data.isEmpty ? Data("{}".utf8) : data
            return try decoder.decode(R.Response.self, from: decodeData)
        } catch {
            throw HTTPError.decodingError(error)
        }
    }

    // MARK: - Private

    /// Sends `request` and validates the response status, retrying as `retryPolicy`
    /// allows for `method`.
    ///
    /// - Returns: The body of the successful (2xx) response.
    /// - Throws: `HTTPError` of the last attempt.
    private func send(_ request: URLRequest, method: HTTPMethod) async throws -> Data {
        var attempt = 1
        while true {
            let failure: HTTPError
            var retryAfter: Duration?
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw HTTPError.invalidResponse
                }
                guard let error = HTTPError.from(statusCode: http.statusCode) else {
                    return data
                }
                failure = error
                retryAfter = RetryPolicy.retryAfter(from: http.value(forHTTPHeaderField: "Retry-After"))
            } catch let error as HTTPError {
                throw error
            } catch {
                failure = .networkError(error)
            }

            guard let delay = retryPolicy.delay(
                beforeRetrying: method,
                after: failure,
                attempt: attempt,
                retryAfter: retryAfter
            ) else {
                throw failure
            }

            // Host only: request paths can carry transaction ids and addresses.
            Log.print.warning("[Network] \(method.rawValue) to \(request.url?.host ?? "unknown host") failed (\(failure.localizedDescription)), retry \(attempt) of \(self.retryPolicy.maxAttempts - 1) in \(delay).")
            do {
                try await retryPolicy.sleep(delay)
            } catch {
                throw HTTPError.networkError(error)
            }
            attempt += 1
        }
    }
}
