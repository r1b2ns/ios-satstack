import Foundation

// MARK: - WalletImportSource

/// The source from which a wallet is reconstructed during an import flow.
///
/// Multiple import formats are supported so the service layer can handle
/// HD wallets, extended public keys, watch-only addresses, and raw private keys
/// through a single entry point.
enum WalletImportSource {

    /// BIP-39 mnemonic word list (12 or 24 words).
    case seedPhrase([String])

    /// A single Bitcoin address imported in watch-only mode.
    case address(String)

    /// An extended public key for watch-only HD tracking.
    /// Mainnet: xpub / ypub / zpub. Signet/Testnet: tpub / upub / vpub.
    ///
    /// `scriptType` applies to `xpub`/`tpub`, whose prefix does not determine it;
    /// `ypub`/`zpub`/`upub`/`vpub` always use the script their prefix implies.
    case xpub(String, scriptType: XpubScriptType)

    /// A Wallet Import Format (WIF) encoded private key.
    case privateKey(String)
}

extension WalletImportSource {

    /// Splits a seed phrase into normalised BIP-39 words: lowercased, with any run of
    /// spaces, tabs or newlines treated as a single separator.
    static func seedWords(from input: String) -> [String] {
        input.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
    }
}

// MARK: - WalletImportError

/// Why an import input was rejected. Each case names the exact problem so the import
/// screen can tell the user what to fix.
enum WalletImportError: LocalizedError, Equatable {

    /// Not a Bitcoin address BDK can parse.
    case invalidAddress

    /// A valid address for another network (e.g. `tb1…` while the app uses mainnet).
    case addressForOtherNetwork

    /// Not an extended public key BDK can turn into the wallet's descriptors.
    case invalidExtendedKey

    /// An extended public key for another network (e.g. `tpub`/`vpub` on mainnet).
    case extendedKeyForOtherNetwork

    /// The seed phrase has a word count BIP-39 does not allow.
    case seedWordCount(Int)

    /// The word at `position` (1-based) is not in the BIP-39 English word list.
    case unknownSeedWord(position: Int)

    /// Every word is valid but the checksum does not match (wrong word or order).
    case invalidSeedChecksum

    /// Any other seed phrase problem.
    case invalidSeedPhrase

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return String(localized: "This is not a valid Bitcoin address. Check that it was copied completely.")
        case .addressForOtherNetwork:
            return String(localized: "This address belongs to another Bitcoin network. This app uses \(NetworkConfig.networkName).")
        case .invalidExtendedKey:
            return String(localized: "This is not a valid extended public key. Check that it was copied completely.")
        case .extendedKeyForOtherNetwork:
            return String(localized: "This extended public key belongs to another Bitcoin network. This app uses \(NetworkConfig.networkName).")
        case .seedWordCount(let count):
            return String(localized: "A seed phrase has 12, 15, 18, 21 or 24 words, but this one has \(count).")
        case .unknownSeedWord(let position):
            return String(localized: "Word \(position) is not a valid seed phrase word. Check its spelling.")
        case .invalidSeedChecksum:
            return String(localized: "These words are not a valid seed phrase. Check that every word is correct and in the right order.")
        case .invalidSeedPhrase:
            return String(localized: "This is not a valid seed phrase.")
        }
    }
}

// MARK: - WalletBackupKind

/// The type of backup data available for a wallet.
enum WalletBackupKind {

    /// BIP-39 seed phrase for a fully-owned HD wallet.
    ///
    /// Storing or displaying these words must be done with extreme care.
    case seedPhrase([String])

    /// A watch-only descriptor (address or xpub) that carries no spending capability.
    ///
    /// No sensitive backup is needed, only the descriptor itself.
    case watchOnly(descriptor: String)
}

// MARK: - WalletBackup

/// Backup metadata associated with a wallet.
struct WalletBackup {

    /// The wallet this backup belongs to.
    let walletId: UUID

    /// The kind and payload of the backup.
    let kind: WalletBackupKind
}

// MARK: - WalletCreationResult

/// The result returned after successfully creating a brand-new wallet.
struct WalletCreationResult {

    /// The newly created wallet record. Mutable so the caller can apply a display name.
    var wallet: Wallet

    /// The backup that must be shown to and confirmed by the user.
    let backup: WalletBackup
}

// MARK: - WalletBalance

/// A wallet's balance, split by whether it can be spent now.
struct WalletBalance: Equatable {

    /// Confirmed coins plus unconfirmed change of the wallet's own transactions (BDK's
    /// `trustedSpendable`): what can be sent now without relying on a transaction someone
    /// else could still replace.
    var spendableSats: UInt64

    /// Unconfirmed coins received from others, plus immature coinbase outputs: part of
    /// the wallet, but not spendable until confirmed.
    var pendingSats: UInt64

    /// Everything the wallet holds.
    var totalSats: UInt64 { spendableSats + pendingSats }
}

// MARK: - PreparedTransaction

/// A transaction that has been built — coins selected, change and fee computed — but
/// not signed or broadcast yet.
///
/// The review screen shows these exact numbers, and `signAndBroadcast(_:from:)` signs
/// and sends this same transaction, so the fee the user approves is the fee they pay.
struct PreparedTransaction: Equatable {

    /// The wallet whose coins this transaction spends.
    let walletId: UUID

    /// The recipient Bitcoin address.
    let recipientAddress: String

    /// The amount paid to the recipient, in satoshis.
    let amountSats: UInt64

    /// The absolute fee (inputs − outputs), in satoshis.
    let feeSats: UInt64

    /// The virtual size of the signed transaction, in vbytes.
    let vsize: UInt64

    /// The fee rate the user picked, in sat/vB.
    let requestedFeeRateSatVB: UInt64

    /// The unsigned transaction (base64 PSBT). Opaque to everything but the wallet service.
    let psbtBase64: String

    /// The fee rate actually paid, in sat/vB (`feeSats / vsize`).
    var effectiveFeeRateSatVB: Double {
        vsize > 0 ? Double(feeSats) / Double(vsize) : 0
    }

    /// What leaves the wallet: amount plus fee, in satoshis.
    var totalSats: UInt64 { amountSats + feeSats }
}

// MARK: - WalletServiceError

/// Errors thrown by `WalletServiceProtocol` implementations.
enum WalletServiceError: LocalizedError {

    /// The import source could not be parsed or validated.
    case invalidImportSource(String)

    /// No backup exists for the requested wallet (e.g. watch-only).
    case backupUnavailable

    /// The transaction could not be built, signed, or broadcast.
    case broadcastFailed(String)

    /// The wallet cannot cover the amount plus the network fee.
    case insufficientFunds(neededSats: UInt64, availableSats: UInt64)

    /// The amount is too small to be relayed by the network.
    case amountBelowDustLimit

    /// The wallet changed after the transaction was reviewed (e.g. its coins were spent),
    /// so the reviewed transaction can no longer be sent as is.
    case staleTransaction

    /// The wallet's local database exists but could not be opened (e.g. it is busy or
    /// belongs to other descriptors). It is left untouched.
    case walletDatabaseUnavailable(String)

    /// A generic failure with an underlying reason.
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .invalidImportSource(let reason): return reason
        case .backupUnavailable:               return String(localized: "No backup is available for this wallet.")
        case .broadcastFailed(let reason):     return String(localized: "Broadcast failed: \(reason)")
        case .insufficientFunds(let needed, let available):
            return String(localized: "Insufficient funds: this transaction needs \(needed) sats including the network fee, but only \(available) sats are available.")
        case .amountBelowDustLimit:
            return String(localized: "The amount is too small to send. Bitcoin nodes do not relay outputs this small.")
        case .staleTransaction:
            return String(localized: "Your wallet changed after this transaction was reviewed. Go back and review it again.")
        case .walletDatabaseUnavailable(let reason):
            return String(localized: "The wallet's local data could not be opened, so it was left unchanged. Try again in a moment. (\(reason))")
        case .unknown(let reason):             return String(localized: "Wallet service error: \(reason)")
        }
    }
}

// MARK: - WalletServiceProtocol

/// Abstracts wallet lifecycle operations, allowing multiple concrete backends
/// (e.g. a built-in HD wallet library, SatsCard NFC reader) to share the same
/// interface and be swapped without touching the UI layer.
///
/// All methods are `async throws` so implementations can perform key derivation,
/// network requests, or NFC I/O without blocking the caller.
///
/// ```swift
/// let service: WalletServiceProtocol = MockWalletService()
///
/// // Create a new HD wallet
/// let result = try await service.createNewWallet()
///
/// // Import from seed phrase
/// let imported = try await service.importWallet(from: .seedPhrase(["word1", …]))
///
/// // Import a watch-only address
/// let watchOnly = try await service.importWallet(from: .address("bc1q…"))
///
/// // Fetch transactions
/// let txs = try await service.fetchWalletTransactions(for: result.wallet)
///
/// // Retrieve backup
/// let backup = try await service.fetchWalletBackup(for: result.wallet)
/// ```
protocol WalletServiceProtocol {

    /// Creates a brand-new HD wallet with a freshly generated BIP-39 seed phrase.
    ///
    /// - Returns: A `WalletCreationResult` containing the new wallet record and
    ///   the backup seed phrase the user must acknowledge.
    func createNewWallet() async throws -> WalletCreationResult

    /// Imports a wallet from an external source.
    ///
    /// The `source` parameter determines which kind of wallet is created:
    /// - `.seedPhrase` → full HD wallet with signing capability
    /// - `.address` / `.xpub` → watch-only wallet (no spending)
    /// - `.privateKey` → single-key wallet with signing capability
    ///
    /// - Parameter source: The credential or descriptor used to reconstruct the wallet.
    /// - Returns: The imported `Wallet` record, ready for use.
    func importWallet(from source: WalletImportSource) async throws -> Wallet

    /// Synchronises the wallet with the blockchain and returns the current balance.
    ///
    /// - Parameters:
    ///   - wallet: The wallet to synchronise and query.
    ///   - onProgress: Called periodically with sync progress. `nil` means indeterminate
    ///     (full scan), `0.0–1.0` means determinate (incremental sync).
    /// - Returns: The balance, split into spendable and pending.
    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> WalletBalance

    /// Fetches the on-chain transaction history for the given wallet.
    ///
    /// Implementations are expected to query the relevant blockchain backend
    /// (e.g. mempool.space, Electrum) and return transactions in
    /// reverse-chronological order (newest first).
    ///
    /// - Parameter wallet: The wallet whose transactions should be fetched.
    /// - Returns: A list of `WalletTransaction` entries, newest first.
    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction]

    /// Synchronises the wallet once and returns both balance and transaction
    /// history in a single pass, avoiding redundant network calls.
    ///
    /// - Parameters:
    ///   - wallet: The wallet to synchronise.
    ///   - onProgress: Called periodically with sync progress. `nil` means indeterminate
    ///     (full scan), `0.0–1.0` means determinate (incremental sync).
    /// - Returns: A tuple with the balance and the transaction list (newest first).
    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction])

    /// Synchronises the wallet with the blockchain and returns the current balance.
    /// Convenience overload without progress reporting.
    func fetchWalletBalance(for wallet: Wallet) async throws -> WalletBalance

    /// Synchronises the wallet once without progress reporting.
    func syncWallet(_ wallet: Wallet) async throws -> (balance: WalletBalance, transactions: [WalletTransaction])

    /// Forces a full scan of the wallet regardless of prior sync history.
    ///
    /// Resets the internal full-scan flag and performs a complete script-pubkey
    /// scan from scratch, catching any address activity that an incremental
    /// sync might miss.
    ///
    /// - Parameters:
    ///   - wallet: The wallet to fully re-scan.
    ///   - onProgress: Called periodically with sync progress. `nil` means indeterminate.
    /// - Returns: A tuple with the balance and the transaction list (newest first).
    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction])

    /// Forces a full scan of the wallet without progress reporting.
    func fullScanWallet(_ wallet: Wallet) async throws -> (balance: WalletBalance, transactions: [WalletTransaction])

    /// Returns the next unused receive address on the external keychain.
    ///
    /// The same address is returned until it receives a payment; only then is a new
    /// one revealed (and its index persisted). This keeps revealed-but-unpaid
    /// addresses within the stop gap that restores and other wallets scan.
    ///
    /// - Parameter wallet: The wallet to derive a receive address from.
    /// - Returns: A Bitcoin address string (e.g. `bc1q…` on mainnet, `tb1q…` on signet).
    func getReceiveAddress(for wallet: Wallet) async throws -> String

    /// Builds — but does not sign or broadcast — a transaction, returning its real fee and size.
    ///
    /// Coin selection decides how many inputs are spent, so the fee is only known once the
    /// transaction is built. Show the returned values to the user before calling
    /// `signAndBroadcast(_:from:)`. Nothing is persisted, so abandoning it has no effect.
    ///
    /// Only wallets with signing capability (i.e. those created from a seed phrase)
    /// can send. Watch-only wallets will fail. Only spendable coins are used (see
    /// `WalletBalance.spendableSats`): unconfirmed coins received from others are not.
    ///
    /// - Parameters:
    ///   - wallet: The wallet to send from (must have a mnemonic phrase).
    ///   - address: The recipient Bitcoin address.
    ///   - amountSats: The amount to send in satoshis.
    ///   - feeRateSatVB: The fee rate in sat/vB.
    /// - Throws: `WalletServiceError.insufficientFunds` when amount + real fee exceed the balance.
    func prepareTransaction(
        from wallet: Wallet,
        to address: String,
        amountSats: UInt64,
        feeRateSatVB: UInt64
    ) async throws -> PreparedTransaction

    /// Signs and broadcasts a transaction returned by `prepareTransaction`, unchanged.
    ///
    /// Throws `WalletServiceError.staleTransaction` instead of sending when the
    /// transaction no longer matches the wallet (e.g. its coins were spent meanwhile).
    ///
    /// Once broadcast, the transaction is recorded in the local wallet as unconfirmed so
    /// its inputs are no longer offered to a later send. Implementations must not throw
    /// after a successful broadcast (e.g. when only persisting fails): a thrown error
    /// tells the user the send failed and invites a duplicate send.
    ///
    /// - Returns: The transaction ID (txid) of the broadcast transaction.
    func signAndBroadcast(_ transaction: PreparedTransaction, from wallet: Wallet) async throws -> String

    /// Retrieves the backup data for the given wallet.
    ///
    /// For HD wallets this returns the seed phrase. For watch-only wallets
    /// this returns the address or xpub descriptor. Callers must display seed
    /// phrase words behind `seedPhrasePrivacyShield()`, which hides them from the
    /// app-switcher snapshot and while the screen is recorded or shared.
    ///
    /// - Parameter wallet: The wallet whose backup should be retrieved.
    /// - Returns: A `WalletBackup` with the appropriate `WalletBackupKind`.
    /// - Throws: `WalletServiceError.backupUnavailable` if no backup exists.
    func fetchWalletBackup(for wallet: Wallet) async throws -> WalletBackup

    /// Deletes everything the service stored on this device for a deleted wallet — its
    /// local database (which holds its descriptors and full history) and sync state —
    /// once any operation still running on it has finished.
    ///
    /// - Parameter walletId: The deleted wallet.
    func deleteWalletData(for walletId: UUID) async throws
}

// MARK: - Default implementations (no-progress overloads)

extension WalletServiceProtocol {

    func fetchWalletBalance(for wallet: Wallet) async throws -> WalletBalance {
        try await fetchWalletBalance(for: wallet, onProgress: { _ in })
    }

    func syncWallet(_ wallet: Wallet) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await syncWallet(wallet, onProgress: { _ in })
    }

    func fullScanWallet(_ wallet: Wallet) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await fullScanWallet(wallet, onProgress: { _ in })
    }
}
