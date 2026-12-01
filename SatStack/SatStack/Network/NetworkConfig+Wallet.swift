import Foundation

#if WALLET_ENABLED
/// Wallet-only network configuration that does not need BitcoinDevKit.
///
/// App-only and compiled only when `WALLET_ENABLED` is set (Debug): Release has no
/// wallet code. The shared, wallet-independent values live in `NetworkConfig`
/// (`Shared/NetworkConfig.swift`); the BDK `Network` lives in `BDKNetworkConfig`.
extension NetworkConfig {

    // MARK: - Electrum

    /// Electrum server `host:port` for the active network. Plain configuration:
    /// wallet sync builds its URL in `BDKNetworkConfig.electrumURL`, and the
    /// Network Status screen uses it for its reachability check.
    static let electrumHost: String = {
        infoPlistValue(for: "BDKElectrumHost")
            ?? (isMainnet ? "electrum.blockstream.info:50002" : "mempool.space:60602")
    }()

    // MARK: - Donation

    /// Bitcoin donation address injected from xcconfig via Info.plist.
    /// The donation screen ships only when `WALLET_ENABLED` is set.
    static let bitcoinAddress: String = infoPlistValue(for: "BitcoinAddress") ?? ""
}
#endif
