import BitcoinDevKit
import Foundation

/// Wallet-only network configuration that requires BitcoinDevKit.
///
/// Built on top of `NetworkConfig`, which owns every BDK-independent value
/// (network name, mempool/Esplora URLs, Electrum host, donation address).
/// Only wallet code should reference this type.
enum BDKNetworkConfig {

    // MARK: - Network

    /// The BDK network used for wallet creation, descriptor derivation, and sync.
    static let network: Network = NetworkConfig.isMainnet ? .bitcoin : .signet

    // MARK: - URLs

    /// Electrum (TCP/SSL) server URL for the active network.
    static let electrumURL: String = "ssl://\(NetworkConfig.electrumHost)"
}
