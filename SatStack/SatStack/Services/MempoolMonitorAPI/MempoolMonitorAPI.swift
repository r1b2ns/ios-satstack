import Foundation

/// Access layer for the Mempool Monitor server API.
///
/// The host and API key are read at runtime from `Info.plist` keys injected
/// by `MEMPOOL_MONITOR_HOST` and `MEMPOOL_MONITOR_HOST_API_KEY` in the xcconfig.
///
/// Every outgoing request carries an `X-API-Key` header when the key is non-empty.
///
/// ```swift
/// try await MempoolMonitorAPI.shared.watchTransaction(
///     txId: "abc123…",
///     deviceToken: "deviceHex…",
///     activityToken: "activityHex…"
/// )
/// ```
final class MempoolMonitorAPI: MempoolMonitorAPIProtocol {

    // MARK: - Shared

    static let shared = MempoolMonitorAPI()

    // MARK: - Dependencies

    /// Server base URL, or `nil` when the configured scheme and host do not form a
    /// valid URL. Requests then fail with `HTTPError.invalidURL`.
    let baseURL: URL?
    let apiKey: String
    private let network: any NetworkProtocol

    // MARK: - Init

    init(
        baseURL: URL?   = MempoolMonitorAPI.resolvedBaseURL(),
        apiKey: String  = MempoolMonitorAPI.resolvedAPIKey(),
        network: any NetworkProtocol = NetworkManager.shared
    ) {
        self.baseURL = baseURL
        self.apiKey  = apiKey
        self.network = network
    }

    // MARK: - Private helpers

    /// Reads `MempoolMonitorScheme` and `MempoolMonitorHost` from Info.plist
    /// (injected by xcconfig) and builds the base URL.
    /// Falls back to `http://localhost:3000` if the keys are absent.
    private static func resolvedBaseURL() -> URL? {
        let scheme = Bundle.main.infoDictionary?["MempoolMonitorScheme"] as? String ?? "http"
        let host   = Bundle.main.infoDictionary?["MempoolMonitorHost"]   as? String ?? "localhost:3000"
        return makeBaseURL(scheme: scheme, host: host)
    }

    /// Builds `scheme://host`, or returns `nil` (and logs an error) when that is not
    /// a valid URL with a host.
    static func makeBaseURL(scheme: String, host: String) -> URL? {
        guard let url = URL(string: "\(scheme)://\(host)"),
              let resolvedHost = url.host, !resolvedHost.isEmpty else {
            Log.print.error("[MempoolMonitorAPI] MempoolMonitorScheme / MempoolMonitorHost do not form a valid server URL; requests will fail.")
            return nil
        }
        return url
    }

    /// Reads `MempoolMonitorHostApiKey` from Info.plist (injected by xcconfig).
    /// Returns an empty string when the key is absent or blank.
    private static func resolvedAPIKey() -> String {
        Bundle.main.infoDictionary?["MempoolMonitorHostApiKey"] as? String ?? ""
    }

    // MARK: - Endpoints

    /// Registers a Bitcoin transaction for monitoring via push notification and Live Activity.
    ///
    /// - Parameters:
    ///   - txId:          Bitcoin transaction hash (64-character hex string).
    ///   - deviceToken:   APNs device token (hex) for the alert push. Omitted from the
    ///                    payload when `nil`: the server then only updates the Live Activity.
    ///   - activityToken: Live Activity push token (hex). Omitted from the payload when `nil`.
    /// - Returns: The current transaction state from the server.
    /// - Throws: `HTTPError.invalidURL` when the configured server URL is invalid,
    ///   or any `HTTPError` from the request.
    @discardableResult
    func watchTransaction(
        txId: String,
        deviceToken: String?,
        activityToken: String?
    ) async throws -> WatchTransactionResponse {
        guard let baseURL else {
            Log.print.error("[MempoolMonitorAPI] Cannot watch a transaction: the server URL is not configured correctly.")
            throw HTTPError.invalidURL
        }
        return try await network.perform(
            WatchTransactionRequest(
                baseURL:       baseURL,
                apiKey:        apiKey,
                txId:          txId,
                deviceToken:   deviceToken,
                activityToken: activityToken
            )
        )
    }

}
