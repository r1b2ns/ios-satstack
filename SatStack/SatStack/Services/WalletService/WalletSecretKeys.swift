import Foundation

// MARK: - WalletSecretKeys

/// Keychain keys under which a wallet's secrets are stored (`KeychainStorable.shared`).
enum WalletSecretKeys {

    /// Prefixes of every wallet secret key. Nothing else in the app uses them.
    static let prefixes = ["wallet.mnemonic.", "wallet.descriptor."]

    /// Key of the wallet's BIP-39 seed phrase.
    static func mnemonic(for id: UUID) -> String { "wallet.mnemonic.\(id.uuidString)" }

    /// Key of the wallet's watch-only descriptor (xpub or address).
    static func descriptor(for id: UUID) -> String { "wallet.descriptor.\(id.uuidString)" }
}

// MARK: - Loading a stored wallet's keys

extension SecretStorable {

    /// Checks for the wallet's seed phrase and reads its descriptor into `wallet`.
    ///
    /// The seed phrase itself is not kept: `wallet.hasSeedPhrase` records that it exists,
    /// and it is read again only by the operation that needs it.
    ///
    /// - Returns: `nil` when the keys were loaded, `.unavailable` when the Keychain
    ///   could not be read (e.g. the device is locked), or `.missing` when it holds
    ///   neither secret for this wallet. A failed read never counts as missing.
    func loadWalletKeys(into wallet: inout Wallet) -> WalletKeyIssue? {
        let id = wallet.id
        do {
            let phrase = try string(forKey: WalletSecretKeys.mnemonic(for: id))
            wallet.hasSeedPhrase  = phrase != nil
            wallet.mnemonicPhrase = nil
            wallet.descriptor     = try string(forKey: WalletSecretKeys.descriptor(for: id))
        } catch {
            Log.print.warning("Keys for wallet \(id) could not be read: \(error.localizedDescription)")
            return .unavailable
        }

        guard wallet.hasSeedPhrase || wallet.descriptor != nil else {
            Log.print.error("Wallet \(id) has a record but no keys in the Keychain.")
            return .missing
        }
        return nil
    }
}
