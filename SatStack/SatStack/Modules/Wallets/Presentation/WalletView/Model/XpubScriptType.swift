import Foundation

/// The script (address type) a watch-only extended public key is tracked with.
///
/// SLIP-0132 keys carry it in their prefix (`zpub`/`vpub` → Native SegWit,
/// `ypub`/`upub` → Nested SegWit). Plain `xpub`/`tpub` keys don't — Ledger Live and
/// others export native-segwit and taproot accounts as `xpub` — so the user picks it
/// when importing one.
enum XpubScriptType: String, Codable, CaseIterable, Identifiable {

    /// P2WPKH, BIP-84 (`bc1q…` / `tb1q…`).
    case nativeSegwit

    /// P2SH-P2WPKH, BIP-49 (`3…` / `2…`).
    case nestedSegwit

    /// P2TR, BIP-86 (`bc1p…` / `tb1p…`).
    case taproot

    /// P2PKH, BIP-44 (`1…` / `m…`, `n…`).
    case legacy

    var id: String { rawValue }

    /// Pre-selected when importing a plain `xpub`/`tpub`: what most current wallets use.
    static let importDefault: XpubScriptType = .nativeSegwit

    /// Name shown in the import picker and wallet settings.
    var title: String {
        switch self {
        case .nativeSegwit: return String(localized: "Native SegWit (BIP-84)")
        case .nestedSegwit: return String(localized: "Nested SegWit (BIP-49)")
        case .taproot:      return String(localized: "Taproot (BIP-86)")
        case .legacy:       return String(localized: "Legacy (BIP-44)")
        }
    }

    /// The script type the key's prefix determines, or `nil` for `xpub`/`tpub`
    /// (and anything unrecognised).
    static func implied(byKey key: String) -> XpubScriptType? {
        if key.hasPrefix("zpub") || key.hasPrefix("vpub") { return .nativeSegwit }
        if key.hasPrefix("ypub") || key.hasPrefix("upub") { return .nestedSegwit }
        return nil
    }

    /// True when the user must pick the script type for `key` (a plain `xpub`/`tpub`).
    static func requiresChoice(forKey key: String) -> Bool {
        key.hasPrefix("xpub") || key.hasPrefix("tpub")
    }

    /// The script type a stored watch-only key is tracked with: the one its prefix
    /// determines, else the one chosen at import, else legacy — the script every
    /// `xpub`/`tpub` imported before the choice existed has always been tracked with.
    static func resolved(forKey key: String, chosen: XpubScriptType?) -> XpubScriptType {
        implied(byKey: key) ?? chosen ?? .legacy
    }

    /// Output descriptor for a standard BIP-32 key (`xpub`/`tpub`) on the given
    /// derivation branch (`0` = receive, `1` = change).
    func descriptor(forStandardKey key: String, branch: Int) -> String {
        switch self {
        case .nativeSegwit: return "wpkh(\(key)/\(branch)/*)"
        case .nestedSegwit: return "sh(wpkh(\(key)/\(branch)/*))"
        case .taproot:      return "tr(\(key)/\(branch)/*)"
        case .legacy:       return "pkh(\(key)/\(branch)/*)"
        }
    }
}
