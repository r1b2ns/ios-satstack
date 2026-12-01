import Foundation

/// Access layer for the mempool.space public API.
///
/// Provides Bitcoin network data — prices, difficulty adjustment, block info and
/// recommended fees — and uses `NetworkManager` internally, exposing high-level
/// domain-oriented methods.
///
/// ```swift
/// let fees = try await MempoolSpaceAPI.shared.fetchRecommendedFees()
/// let block = try await MempoolSpaceAPI.shared.fetchBlock(hash: "000000000019d6…")
/// ```
final class MempoolSpaceAPI: MempoolSpaceAPIProtocol {

    // MARK: - Shared

    static let shared = MempoolSpaceAPI()

    // MARK: - Dependencies

    private let network: any NetworkProtocol

    /// Esplora REST base URL every request is sent to (e.g. `https://mempool.space/api`).
    let baseURL: URL

    // MARK: - Init

    /// - Parameters:
    ///   - network: Executes the requests.
    ///   - baseURL: Esplora REST base URL. Defaults to the URL configured for the
    ///     active network in `NetworkConfig` (signet in Debug, mainnet in Release).
    init(
        network: any NetworkProtocol = NetworkManager.shared,
        baseURL: URL = MempoolSpaceAPI.configuredBaseURL
    ) {
        self.network = network
        self.baseURL = baseURL
    }

    /// Esplora base URL for the active network, read from `NetworkConfig`.
    /// Falls back to mainnet mempool.space if the configured value is not a valid URL.
    static var configuredBaseURL: URL {
        URL(string: NetworkConfig.esploraURL) ?? fallbackBaseURL
    }

    // Safe: compile-time constant, valid URL literal.
    private static let fallbackBaseURL = URL(string: "https://mempool.space/api")!

    // MARK: - Endpoints

    /// Fetches the current Bitcoin price in multiple fiat currencies.
    func fetchPrices() async throws -> PricesResponse {
        try await network.perform(GetPricesRequest(baseURL: baseURL))
    }

    /// Fetches Bitcoin mining difficulty adjustment statistics for the current epoch.
    func fetchDifficultyAdjustment() async throws -> DifficultyAdjustmentResponse {
        try await network.perform(GetDifficultyAdjustmentRequest(baseURL: baseURL))
    }

    /// Fetches metadata for a Bitcoin block by its hash.
    ///
    /// - Parameter hash: 64-character hex block hash.
    func fetchBlock(hash: String) async throws -> BlockResponse {
        try await network.perform(GetBlockRequest(baseURL: baseURL, blockHash: hash))
    }

    /// Fetches the current recommended Bitcoin transaction fee rates.
    func fetchRecommendedFees() async throws -> RecommendedFeesResponse {
        try await network.perform(GetRecommendedFeesRequest(baseURL: baseURL))
    }

    /// Fetches the current best block height (chain tip).
    func fetchBlockTipHeight() async throws -> Int {
        try await network.perform(GetBlockTipHeightRequest(baseURL: baseURL))
    }

    /// Fetches metadata and confirmation status for a Bitcoin transaction.
    ///
    /// - Parameter txId: 64-character hex transaction ID.
    func fetchTransaction(txId: String) async throws -> MempoolTransactionResponse {
        try await network.perform(GetMempoolTransactionRequest(baseURL: baseURL, txId: txId))
    }

    /// Fetches on-chain and mempool statistics for a Bitcoin address.
    ///
    /// - Parameter address: A Bitcoin address (bc1…, tb1…, 1…, 3…).
    func fetchAddressInfo(address: String) async throws -> AddressInfoResponse {
        try await network.perform(GetAddressInfoRequest(baseURL: baseURL, address: address))
    }

    /// Fetches the transaction history for a Bitcoin address.
    ///
    /// - Parameter address: A Bitcoin address (bc1…, tb1…, 1…, 3…).
    func fetchAddressTransactions(address: String) async throws -> [AddressTransactionResponse] {
        try await network.perform(GetAddressTransactionsRequest(baseURL: baseURL, address: address))
    }
}
