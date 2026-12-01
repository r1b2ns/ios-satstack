import Combine
import Foundation

/// Represents a tracked wallet entry.
struct Wallet: Identifiable, Codable {

    let id: UUID

    /// User-defined wallet name.
    var name: String

    /// Visual theme that determines the card appearance.
    let theme: WalletTheme

    /// Current balance in BTC — everything the wallet holds, pending coins included.
    /// Updated and persisted after each successful sync.
    var balanceBTC: Double

    /// `balanceBTC` in satoshis, rounded to the nearest satoshi.
    /// Use this for any arithmetic or comparison instead of scaling the `Double`.
    var balanceSats: UInt64 { BitcoinAmount.sats(fromBitcoin: balanceBTC) }

    /// The part of the balance not spendable yet (`WalletBalance.pendingSats`): unconfirmed
    /// coins received from others. Updated and persisted with the balance; `nil` until the
    /// first sync that reports it.
    var pendingSats: UInt64? = nil

    /// What can be sent now: the balance without its pending part.
    var spendableSats: UInt64 { balanceSats - min(balanceSats, pendingSats ?? 0) }

    /// BIP-39 mnemonic phrase (space-separated words). Nil for watch-only wallets.
    ///
    /// **Not encoded/decoded.** Loaded exclusively from the iOS Keychain after SwiftData
    /// deserialization — never written to SwiftData storage.
    var mnemonicPhrase: String? = nil

    /// Original import descriptor (xpub or Bitcoin address) for watch-only wallets.
    /// Used for duplicate detection. Nil for seed-based wallets.
    ///
    /// **Not encoded/decoded.** Loaded exclusively from the iOS Keychain after SwiftData
    /// deserialization — never written to SwiftData storage.
    var descriptor: String? = nil

    /// Script type a watch-only extended public key is tracked with, as stored at import.
    ///
    /// `nil` for seed and address wallets, and for `xpub`/`tpub` wallets imported before
    /// the type could be chosen: those keep the legacy (P2PKH) script they have always
    /// been tracked with (see `XpubScriptType.resolved(forKey:chosen:)`). Not sensitive,
    /// so it is persisted in SwiftData.
    var xpubScriptType: XpubScriptType? = nil

    init(
        id: UUID,
        name: String,
        theme: WalletTheme,
        balanceBTC: Double,
        mnemonicPhrase: String? = nil,
        descriptor: String? = nil,
        xpubScriptType: XpubScriptType? = nil
    ) {
        self.id = id
        self.name = name
        self.theme = theme
        self.balanceBTC = balanceBTC
        self.mnemonicPhrase = mnemonicPhrase
        self.descriptor = descriptor
        self.xpubScriptType = xpubScriptType
    }

    /// Prefixes of the extended public keys a watch-only wallet can track:
    /// `xpub`/`ypub`/`zpub` on mainnet, `tpub`/`upub`/`vpub` on signet and testnet.
    static let extendedKeyPrefixes = ["xpub", "ypub", "zpub", "tpub", "upub", "vpub"]

    /// Whether this wallet is a single-address watch-only import.
    ///
    /// A watch-only wallet tracks either an extended public key or an address (validated
    /// with BDK at import), so any other descriptor is an address — whatever its format:
    /// `bc1…`, `1…` and `3…` on mainnet, `tb1…`, `m…`, `n…` and `2…` on signet.
    /// Address wallets use the mempool.space API instead of BDK for sync.
    var isAddressWallet: Bool {
        guard mnemonicPhrase == nil, let descriptor else { return false }
        return !Self.extendedKeyPrefixes.contains { descriptor.hasPrefix($0) }
    }

    // MARK: - Codable (sensitive fields excluded)

    /// Encodes/decodes only the non-sensitive fields persisted in SwiftData.
    /// `mnemonicPhrase` and `descriptor` are intentionally omitted — they live
    /// exclusively in the iOS Keychain, keyed by the wallet's UUID.
    private enum CodingKeys: String, CodingKey {
        case id, name, theme, balanceBTC, pendingSats, xpubScriptType
    }
}
