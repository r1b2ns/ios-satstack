import Foundation

// MARK: - Settings

/// The Bitcoin network a build uses and the mempool.space URLs that follow from it.
///
/// A plain value built from Info.plist values (`NetworkConfig.current`), or directly
/// in tests. It must not depend on BitcoinDevKit or on app-only code: the widget
/// extension compiles it too.
struct NetworkSettings: Equatable, Sendable {

    /// mempool.space host used on mainnet when the Info.plist names none.
    static let defaultMainnetMempoolBase = "mempool.space"

    /// mempool.space host and path used on signet when the Info.plist names none.
    static let defaultSignetMempoolBase = "mempool.space/signet"

    /// `true` for Bitcoin mainnet, `false` for signet.
    let isMainnet: Bool

    /// mempool.space host and path, without a scheme (e.g. `mempool.space/signet`).
    let mempoolBase: String

    /// - Parameters:
    ///   - isMainnet: `true` for mainnet, `false` for signet.
    ///   - mempoolBase: mempool.space host and path; `nil` uses the network's default.
    init(isMainnet: Bool, mempoolBase: String? = nil) {
        self.isMainnet = isMainnet
        self.mempoolBase = mempoolBase
            ?? (isMainnet ? Self.defaultMainnetMempoolBase : Self.defaultSignetMempoolBase)
    }

    /// Reads the settings from Info.plist values.
    ///
    /// `BDKNetwork` is `bitcoin` (or `mainnet`) for mainnet; any other value, or none,
    /// means signet. `BDKMempoolBase` is the mempool.space host and path. A missing or
    /// empty value falls back to signet and to the network's default host.
    init(infoDictionary: [String: Any]?) {
        let network = Self.nonEmptyString(infoDictionary?[NetworkConfig.InfoPlistKey.network])
        let isMainnet: Bool
        switch network?.lowercased() {
        case "bitcoin", "mainnet": isMainnet = true
        default:                   isMainnet = false
        }
        self.init(
            isMainnet: isMainnet,
            mempoolBase: Self.nonEmptyString(infoDictionary?[NetworkConfig.InfoPlistKey.mempoolBase])
        )
    }

    // MARK: - Network

    /// Network name for UI and log messages.
    var networkName: String {
        isMainnet ? "mainnet" : "signet"
    }

    // MARK: - URLs

    /// Esplora (HTTP REST) base URL.
    var esploraURL: String {
        "https://\(mempoolBase)/api"
    }

    /// mempool.space base URL for viewing transactions.
    var mempoolExplorerURL: String {
        "https://\(mempoolBase)"
    }

    /// The mempool.space page of the transaction `txid`.
    func transactionURL(txid: String) -> URL? {
        URL(string: "\(mempoolExplorerURL)/tx/\(txid)")
    }

    /// The Esplora REST endpoint at `path` (e.g. `v1/prices`).
    func apiURL(path: String) -> URL? {
        URL(string: "\(esploraURL)/\(path)")
    }

    // MARK: - Market data endpoints

    /// `GET /v1/fees/recommended`: the recommended fee rates.
    var recommendedFeesURL: URL? {
        apiURL(path: "v1/fees/recommended")
    }

    /// `GET /v1/difficulty-adjustment`: the difficulty epoch, and from it the block height.
    var difficultyAdjustmentURL: URL? {
        apiURL(path: "v1/difficulty-adjustment")
    }

    /// `GET /v1/prices`: the Bitcoin price in every supported fiat currency.
    var pricesURL: URL? {
        apiURL(path: "v1/prices")
    }

    // MARK: - Helpers

    /// `value` as a string, or `nil` when it is not a string or is empty.
    static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String, !string.isEmpty else { return nil }
        return string
    }
}

// MARK: - Build configuration

/// The wallet-independent network configuration of this build, shared by the app and
/// the widget extension.
///
/// Values are read from the running target's `Info.plist`. `project.yml` gives the app
/// and the widget the same keys, filled from the same xcconfig build settings:
/// - **Debug.xcconfig** → Signet (test network)
/// - **Release.xcconfig** → Mainnet (production)
///
/// so the widgets of a build always show data from the network its app uses.
///
/// This type must not depend on BitcoinDevKit: non-wallet features (mempool.space
/// API, Settings, transaction list, widgets) use it so they keep building when wallet
/// code is excluded. Wallet-only values live in `NetworkConfig+Wallet.swift` (Electrum,
/// donation address) and `BDKNetworkConfig` (BDK `Network`).
///
/// See `Configs/Debug.xcconfig` and `Configs/Release.xcconfig` for the raw values.
enum NetworkConfig {

    /// Info.plist keys set in `project.yml` for the app and the widget extension.
    enum InfoPlistKey {
        /// `BDK_NETWORK`: `bitcoin` (mainnet) or `signet`.
        static let network = "BDKNetwork"
        /// `BDK_MEMPOOL_BASE`: mempool.space host and path, without a scheme.
        static let mempoolBase = "BDKMempoolBase"
    }

    /// The settings of this build, read once from the main bundle's `Info.plist`.
    static let current = NetworkSettings(infoDictionary: Bundle.main.infoDictionary)

    /// The non-empty string stored under `key` in the main bundle's `Info.plist`.
    static func infoPlistValue(for key: String) -> String? {
        NetworkSettings.nonEmptyString(Bundle.main.infoDictionary?[key])
    }

    // MARK: - Network

    /// `true` when the build targets Bitcoin mainnet, `false` for signet.
    static var isMainnet: Bool {
        current.isMainnet
    }

    /// Network name for UI and log messages.
    static var networkName: String {
        current.networkName
    }

    // MARK: - URLs

    /// Esplora (HTTP REST) base URL for the active network.
    static var esploraURL: String {
        current.esploraURL
    }

    /// Mempool.space base URL for viewing transactions on the active network.
    static var mempoolExplorerURL: String {
        current.mempoolExplorerURL
    }

    /// Returns the full mempool.space URL for a given transaction ID.
    static func transactionURL(txid: String) -> URL? {
        current.transactionURL(txid: txid)
    }
}
