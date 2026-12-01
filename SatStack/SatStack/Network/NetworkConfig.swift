import Foundation

/// Centralised, wallet-independent network configuration.
///
/// All values are read from `Info.plist` build settings injected via xcconfig files:
/// - **Debug.xcconfig** → Signet (test network)
/// - **Release.xcconfig** → Mainnet (production)
///
/// This type must not depend on BitcoinDevKit: non-wallet features (mempool.space
/// API, Settings, transaction list) use it so they keep building when wallet code
/// is excluded. Wallet-only values (BDK `Network`, Electrum) live in `BDKNetworkConfig`.
///
/// See `Configs/Debug.xcconfig` and `Configs/Release.xcconfig` for the raw values.
enum NetworkConfig {

    // MARK: - Info.plist helpers

    /// Returns the string stored under `key` in the main bundle's `Info.plist`.
    private static func infoPlistValue(for key: String) -> String? {
        Bundle.main.infoDictionary?[key] as? String
    }

    // MARK: - Network

    /// `true` when the app targets Bitcoin mainnet, `false` for signet.
    static let isMainnet: Bool = {
        guard let value = infoPlistValue(for: "BDKNetwork") else {
            Log.print.warning("[NetworkConfig] BDKNetwork not found in Info.plist, defaulting to signet.")
            return false
        }
        switch value.lowercased() {
        case "bitcoin", "mainnet":
            return true
        default:
            return false
        }
    }()

    /// Human-readable network name for UI and log messages.
    static var networkName: String {
        isMainnet ? "mainnet" : "signet"
    }

    // MARK: - URLs

    /// Mempool.space base host/path (without scheme) for the active network.
    static let mempoolBase: String = {
        infoPlistValue(for: "BDKMempoolBase")
            ?? (isMainnet ? "mempool.space" : "mempool.space/signet")
    }()

    /// Esplora (HTTP REST) base URL for the active network.
    static let esploraURL: String = "https://\(mempoolBase)/api"

    /// Mempool.space base URL for viewing transactions on the active network.
    static let mempoolExplorerURL: String = "https://\(mempoolBase)"

    /// Returns the full mempool.space URL for a given transaction ID.
    static func transactionURL(txid: String) -> URL? {
        URL(string: "\(mempoolExplorerURL)/tx/\(txid)")
    }

    #if WALLET_ENABLED
    /// Electrum server `host:port` for the active network. Plain configuration:
    /// wallet sync builds its URL in `BDKNetworkConfig.electrumURL`, and the
    /// Network Status screen uses it for its reachability check.
    /// Wallet-only, so it exists only when `WALLET_ENABLED` is set.
    static let electrumHost: String = {
        infoPlistValue(for: "BDKElectrumHost")
            ?? (isMainnet ? "electrum.blockstream.info:50002" : "mempool.space:60602")
    }()

    // MARK: - Donation

    /// Bitcoin donation address injected from xcconfig via Info.plist.
    /// The donation screen ships only when `WALLET_ENABLED` is set.
    static let bitcoinAddress: String = infoPlistValue(for: "BitcoinAddress") ?? ""
    #endif
}
