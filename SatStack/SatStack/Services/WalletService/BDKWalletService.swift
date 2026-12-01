import BitcoinDevKit
import CryptoKit
import Foundation

// MARK: - BlockchainBackend

/// The blockchain data source used by `BDKWalletService` for wallet synchronisation.
enum BlockchainBackend {

    /// HTTP-based Esplora API (e.g. mempool.space).
    case esplora

    /// TCP-based Electrum protocol server.
    case electrum
    
    var url: String {
        switch self {
        case .esplora:  return NetworkConfig.esploraURL
        case .electrum: return BDKNetworkConfig.electrumURL
        }
    }
}

// MARK: - BDKWalletService

/// Production implementation of `WalletServiceProtocol` backed by the Bitcoin Dev Kit.
///
/// ### Sync strategy
/// Every wallet starts life needing a **full scan** — BDK walks every derived
/// script pubkey until it finds a gap of `stopGap` addresses with no history.
/// Once that full scan succeeds the fact is persisted in `UserDefaults`.
/// All subsequent refreshes use an **incremental sync** (`startSyncWithRevealedSpks`)
/// which only checks the scripts already revealed by the keychain, making it
/// much faster.
///
/// ### Backend
/// The sync backend is configurable via `BlockchainBackend` — either Esplora (HTTP)
/// or Electrum (TCP). Defaults to mempool.space Esplora.
///
/// ### Progress reporting
/// Both paths attach a script inspector that logs progress to the console via
/// `Log.print` — `WalletFullScanScriptInspector` for full scans and
/// `WalletSyncScriptInspector` for incremental syncs.
///
/// ### Threading
/// Every BDK call blocks, so each operation runs on its wallet's serial queue
/// (`BDKWalletQueue`): never on Swift's cooperative thread pool, and never at the same
/// time as another operation on the same wallet — even one started by another instance.
struct BDKWalletService: WalletServiceProtocol {

    /// The blockchain backend used for wallet synchronisation.
    let backend: BlockchainBackend

    /// Serialises the BDK work of each wallet. Shared by every instance by default.
    let walletQueue: BDKWalletQueue

    /// Where a stored wallet's seed phrase is read from when an operation needs it.
    let secrets: SecretStorable

    init(
        backend: BlockchainBackend = .electrum,
        walletQueue: BDKWalletQueue = .shared,
        secrets: SecretStorable = KeychainStorable.shared
    ) {
        self.backend = backend
        self.walletQueue = walletQueue
        self.secrets = secrets
    }

    // MARK: - createNewWallet

    func createNewWallet() async throws -> WalletCreationResult {
        let walletId = UUID()
        return try await walletQueue.run(walletId: walletId) { _ in
            try createNewWallet(id: walletId)
        }
    }

    /// Generates the seed and creates the wallet's database. Runs on the wallet's queue.
    private func createNewWallet(id walletId: UUID) throws -> WalletCreationResult {
        let mnemonic = Mnemonic(wordCount: .words12)
        let phrase = mnemonic.description
        let words = phrase.components(separatedBy: " ")

        let secretKey = DescriptorSecretKey(network: BDKNetworkConfig.network, mnemonic: mnemonic, password: nil)
        let externalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, network: BDKNetworkConfig.network)
        let internalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .internal, network: BDKNetworkConfig.network)

        let dbPath = Self.walletDatabasePath(for: walletId)
        let persister = try Persister.newSqlite(path: dbPath)
        let bdkWallet = try BitcoinDevKit.Wallet(
            descriptor: externalDescriptor,
            changeDescriptor: internalDescriptor,
            network: BDKNetworkConfig.network,
            persister: persister
        )
        // Persist the initial wallet state so Wallet.load succeeds on next open.
        _ = try bdkWallet.persist(persister: persister)
        Self.excludeFromBackup(databaseAtPath: dbPath)
        Log.print.info("[BDK] New wallet created and persisted: \(walletId.uuidString)")

        let wallet = Wallet(id: walletId, name: "My Wallet", theme: .bitcoin, balanceBTC: 0.0, mnemonicPhrase: phrase)
        let backup = WalletBackup(walletId: walletId, kind: .seedPhrase(words))
        return WalletCreationResult(wallet: wallet, backup: backup)
    }

    // MARK: - importWallet

    func importWallet(from source: WalletImportSource) async throws -> Wallet {
        switch source {
        case .seedPhrase(let words):
            let phrase = WalletImportSource.seedWords(from: words.joined(separator: " ")).joined(separator: " ")
            let mnemonic = try Self.parseMnemonic(phrase)
            let walletId = UUID()

            return try await walletQueue.run(walletId: walletId) { _ in
                let secretKey = DescriptorSecretKey(network: BDKNetworkConfig.network, mnemonic: mnemonic, password: nil)
                let externalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, network: BDKNetworkConfig.network)
                let internalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .internal, network: BDKNetworkConfig.network)

                let dbPath = Self.walletDatabasePath(for: walletId)
                let persister = try Persister.newSqlite(path: dbPath)
                let bdkWallet = try BitcoinDevKit.Wallet(
                    descriptor: externalDescriptor,
                    changeDescriptor: internalDescriptor,
                    network: BDKNetworkConfig.network,
                    persister: persister
                )
                // Persist the initial wallet state so Wallet.load succeeds on next open.
                _ = try bdkWallet.persist(persister: persister)
                Self.excludeFromBackup(databaseAtPath: dbPath)
                Log.print.info("[BDK] Imported wallet created and persisted: \(walletId.uuidString)")

                return Wallet(id: walletId, name: "Imported Wallet", theme: .bitcoin, balanceBTC: 0.0, mnemonicPhrase: phrase)
            }

        case .address(let address):
            try Self.validateAddress(address)
            let walletId = UUID()
            // Address wallets use the `addr()` descriptor which does not support
            // BDK's `startFullScan()`. Mark the full scan as already completed so
            // `syncOrFullScan` always uses incremental sync for this wallet.
            Self.markFullScanCompleted(for: walletId)
            return Wallet(id: walletId, name: "Watch-only", theme: .watchOnly, balanceBTC: 0.0, descriptor: address)

        case .xpub(let key, let requestedScriptType):
            let scriptType = XpubScriptType.implied(byKey: key) ?? requestedScriptType
            try Self.validateExtendedKey(key, scriptType: scriptType)
            return Wallet(
                id: UUID(),
                name: "Watch-only",
                theme: .watchOnly,
                balanceBTC: 0.0,
                descriptor: key,
                xpubScriptType: scriptType
            )

        case .privateKey:
            throw WalletServiceError.invalidImportSource("Private key import is not yet supported.")
        }
    }

    // MARK: - fetchWalletBalance

    /// Synchronises the wallet (full scan or incremental) and returns its balance.
    /// Address wallets use the mempool.space REST API instead of BDK sync.
    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> WalletBalance {
        if wallet.isAddressWallet, let address = wallet.descriptor {
            let result = try await Self.syncAddressWallet(address: address)
            return result.balance
        }
        return try await walletQueue.run(walletId: wallet.id) { operation in
            let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
            try syncOrFullScan(bdkWallet, persister: persister, walletId: wallet.id, operation: operation, onProgress: onProgress)
            return Self.walletBalance(of: bdkWallet)
        }
    }

    // MARK: - fetchWalletTransactions

    /// Synchronises the wallet (full scan or incremental) and returns the transaction
    /// history sorted newest-first with net BTC values (positive = received, negative = sent).
    /// Address wallets use the mempool.space REST API instead of BDK sync.
    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction] {
        if wallet.isAddressWallet, let address = wallet.descriptor {
            let result = try await Self.syncAddressWallet(address: address)
            return result.transactions
        }
        return try await walletQueue.run(walletId: wallet.id) { operation in
            let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
            try syncOrFullScan(bdkWallet, persister: persister, walletId: wallet.id, operation: operation, onProgress: { _ in })
            return Self.extractTransactions(from: bdkWallet)
        }
    }

    // MARK: - syncWallet

    /// Loads the BDK wallet, syncs **once**, and returns both the balance and the
    /// transaction list in a single pass — avoiding the redundant double-sync that
    /// happens when `fetchWalletBalance` and `fetchWalletTransactions` are called
    /// independently.
    /// Address wallets use the mempool.space REST API instead of BDK sync.
    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        if wallet.isAddressWallet, let address = wallet.descriptor {
            return try await Self.syncAddressWallet(address: address)
        }
        return try await walletQueue.run(walletId: wallet.id) { operation in
            let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
            try syncOrFullScan(bdkWallet, persister: persister, walletId: wallet.id, operation: operation, onProgress: onProgress)
            let balance = Self.walletBalance(of: bdkWallet)
            let transactions = Self.extractTransactions(from: bdkWallet)
            return (balance, transactions)
        }
    }

    // MARK: - fullScanWallet

    /// Always performs a full scan — never an incremental sync — and marks it completed
    /// on success. The flag is reset first, so if the scan fails the next sync scans
    /// fully again.
    /// Address wallets simply re-fetch from the mempool.space API.
    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        if wallet.isAddressWallet, let address = wallet.descriptor {
            return try await Self.syncAddressWallet(address: address)
        }
        return try await walletQueue.run(walletId: wallet.id) { operation in
            Self.resetFullScanFlag(for: wallet.id)
            let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
            Log.print.info("[BDK] Starting forced full scan for wallet \(wallet.id.uuidString)")
            try performFullScan(bdkWallet, persister: persister, walletId: wallet.id, operation: operation, onProgress: onProgress)
            Self.markFullScanCompleted(for: wallet.id)
            let balance = Self.walletBalance(of: bdkWallet)
            let transactions = Self.extractTransactions(from: bdkWallet)
            return (balance, transactions)
        }
    }

    // MARK: - getReceiveAddress

    /// Returns the lowest receive address that has not been paid yet, revealing a new one
    /// only once every revealed address has been used. Opening Receive repeatedly therefore
    /// shows the same address until it is paid, instead of walking past the 20-address stop
    /// gap — beyond which a restore (or another wallet) would not find later payments.
    func getReceiveAddress(for wallet: Wallet) async throws -> String {
        try await walletQueue.run(walletId: wallet.id) { _ in
            let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
            let addressInfo = bdkWallet.nextUnusedAddress(keychain: .external)
            // Persist a newly revealed index so the address is not handed out again for another payment.
            _ = try bdkWallet.persist(persister: persister)
            let address = addressInfo.address.description
            Log.print.info("[BDK] Receive address derived (index \(addressInfo.index)): \(address)")
            return address
        }
    }

    // MARK: - prepareTransaction

    func prepareTransaction(
        from wallet: Wallet,
        to address: String,
        amountSats: UInt64,
        feeRateSatVB: UInt64
    ) async throws -> PreparedTransaction {
        guard wallet.hasSeedPhrase else {
            throw WalletServiceError.broadcastFailed("Watch-only wallets cannot sign transactions.")
        }
        return try await walletQueue.run(walletId: wallet.id) { _ in
            try buildTransaction(from: wallet, to: address, amountSats: amountSats, feeRateSatVB: feeRateSatVB)
        }
    }

    /// Builds and measures the transaction. Runs on the wallet's queue.
    private func buildTransaction(
        from wallet: Wallet,
        to address: String,
        amountSats: UInt64,
        feeRateSatVB: UInt64
    ) throws -> PreparedTransaction {
        // Never persisted here: the change address revealed by TxBuilder is only saved
        // once the transaction is actually broadcast (see `signAndBroadcast`).
        let (bdkWallet, _) = try loadBDKWallet(for: wallet)

        let recipientAddress = try Address(address: address, network: BDKNetworkConfig.network)
        let rate = try FeeRate.fromSatPerVb(satVb: feeRateSatVB)

        let psbt: Psbt
        do {
            psbt = try TxBuilder()
                .addRecipient(script: recipientAddress.scriptPubkey(), amount: Amount.fromSat(satoshi: amountSats))
                .feeRate(feeRate: rate)
                .unspendable(unspendable: Self.untrustedPendingOutpoints(of: bdkWallet))
                .finish(wallet: bdkWallet)
        } catch CreateTxError.InsufficientFunds(let needed, let available) {
            throw WalletServiceError.insufficientFunds(neededSats: needed, availableSats: available)
        } catch CreateTxError.CoinSelection(let message) {
            // Coin selection reports a shortfall only as text — e.g. when every coin is
            // pending and excluded above.
            guard let shortfall = Self.insufficientFunds(fromCoinSelectionMessage: message) else {
                throw CreateTxError.CoinSelection(errorMessage: message)
            }
            throw WalletServiceError.insufficientFunds(neededSats: shortfall.needed, availableSats: shortfall.available)
        } catch CreateTxError.OutputBelowDustLimit(_) {
            throw WalletServiceError.amountBelowDustLimit
        }

        // Coin selection is done, so the fee (inputs − outputs) is final.
        let feeSats = try psbt.fee()
        let unsignedPsbt = psbt.serialize()

        // The size depends on the signatures. Measure it on a throwaway signed copy that
        // never leaves this method; `signAndBroadcast` signs the unsigned original again.
        let sizeProbe = try Psbt(psbtBase64: unsignedPsbt)
        guard try bdkWallet.sign(psbt: sizeProbe) else {
            throw WalletServiceError.broadcastFailed("Transaction signing failed — wallet may lack a private key.")
        }
        let vsize = try sizeProbe.extractTx().vsize()

        Log.print.info("[BDK] Transaction prepared: \(amountSats) sats + fee \(feeSats) sats, \(vsize) vB")
        return PreparedTransaction(
            walletId: wallet.id,
            recipientAddress: address,
            amountSats: amountSats,
            feeSats: feeSats,
            vsize: vsize,
            requestedFeeRateSatVB: feeRateSatVB,
            psbtBase64: unsignedPsbt
        )
    }

    // MARK: - signAndBroadcast

    func signAndBroadcast(_ transaction: PreparedTransaction, from wallet: Wallet) async throws -> String {
        guard wallet.hasSeedPhrase else {
            throw WalletServiceError.broadcastFailed("Watch-only wallets cannot sign transactions.")
        }
        guard transaction.walletId == wallet.id else {
            throw WalletServiceError.staleTransaction
        }
        return try await walletQueue.run(walletId: wallet.id) { operation in
            try signAndBroadcastNow(transaction, from: wallet, operation: operation)
        }
    }

    /// Signs, checks and broadcasts the reviewed transaction. Runs on the wallet's queue.
    private func signAndBroadcastNow(
        _ transaction: PreparedTransaction,
        from wallet: Wallet,
        operation: BDKWalletQueue.Operation
    ) throws -> String {
        let (bdkWallet, persister) = try loadBDKWallet(for: wallet)
        let psbt = try Psbt(psbtBase64: transaction.psbtBase64)

        // The fee the user approved is the fee that gets paid — nothing else is sent.
        guard try psbt.fee() == transaction.feeSats else {
            throw WalletServiceError.staleTransaction
        }

        let signed = try bdkWallet.sign(psbt: psbt)
        guard signed else {
            throw WalletServiceError.broadcastFailed("Transaction signing failed — wallet may lack a private key.")
        }
        let tx = try psbt.extractTx()
        try Self.verify(tx, matches: transaction, in: bdkWallet)

        // Last point at which giving up sends nothing.
        try operation.checkCancellation()

        // Broadcast through the backend the wallet syncs with, so the transaction goes
        // to the server the user chose and not to a third party.
        let txidString = tx.computeTxid().description
        switch backend {
        case .esplora:
            try EsploraClient(url: backend.url).broadcast(transaction: tx)
        case .electrum:
            let acceptedTxid = try ElectrumClient(url: backend.url).transactionBroadcast(tx: tx).description
            if acceptedTxid != txidString {
                Log.print.warning("[BDK] Electrum server returned txid \(acceptedTxid) for broadcast transaction \(txidString)")
            }
        }
        Log.print.info("[BDK] Transaction broadcast successfully via \(String(describing: backend)): \(txidString)")

        // From here on the transaction is on the network: nothing below may throw,
        // or the user would be told the send failed and could send it again.
        Self.recordBroadcastTransaction(tx, in: bdkWallet, persister: persister, txid: txidString)

        return txidString
    }

    // MARK: - fetchWalletBackup

    func fetchWalletBackup(for wallet: Wallet) async throws -> WalletBackup {
        guard wallet.hasSeedPhrase else {
            throw WalletServiceError.backupUnavailable
        }
        let words = try seedPhrase(of: wallet).components(separatedBy: " ")
        return WalletBackup(walletId: wallet.id, kind: .seedPhrase(words))
    }

    // MARK: - deleteWalletData

    /// Runs on the wallet's queue, so a sync still running on the deleted wallet finishes
    /// (and persists) first instead of recreating the file afterwards.
    func deleteWalletData(for walletId: UUID) async throws {
        try await walletQueue.run(walletId: walletId) { _ in
            try Self.removeWalletDatabase(atPath: Self.walletDatabasePath(for: walletId))
            Self.resetFullScanFlag(for: walletId)
            Log.print.info("[BDK] Local data deleted for wallet \(walletId.uuidString)")
        }
    }
}

// MARK: - Import validation

extension BDKWalletService {

    /// Parses a normalised seed phrase with BDK, turning failures into a precise
    /// `WalletImportError`.
    static func parseMnemonic(_ phrase: String) throws -> Mnemonic {
        do {
            return try Mnemonic.fromString(mnemonic: phrase)
        } catch Bip39Error.BadWordCount(let wordCount) {
            throw WalletImportError.seedWordCount(Int(wordCount))
        } catch Bip39Error.UnknownWord(let index) {
            throw WalletImportError.unknownSeedWord(position: Int(index) + 1)
        } catch Bip39Error.InvalidChecksum {
            throw WalletImportError.invalidSeedChecksum
        } catch {
            throw WalletImportError.invalidSeedPhrase
        }
    }

    /// Normalises a typed, pasted or scanned address. An all-upper-case bech32 address —
    /// QR codes use upper case for their compact alphanumeric mode — is lowercased; anything
    /// else is returned unchanged (base58 addresses are case-sensitive, and a mixed-case
    /// bech32 address stays invalid).
    static func normalizedAddress(_ address: String) -> String {
        let lowercased = address.lowercased()
        let isBech32 = ["bc1", "tb1", "bcrt1"].contains { lowercased.hasPrefix($0) }
        return isBech32 && address == address.uppercased() ? lowercased : address
    }

    /// True when BDK parses `text` as a Bitcoin address of any network.
    static func isBitcoinAddress(_ text: String) -> Bool {
        do {
            _ = try Address(address: text, network: BDKNetworkConfig.network)
            return true
        } catch AddressParseError.NetworkValidation {
            return true
        } catch {
            return false
        }
    }

    /// True when BDK parses `address` as an address on `BDKNetworkConfig.network`.
    static func isValidAddress(_ address: String) -> Bool {
        (try? validateAddress(address)) != nil
    }

    /// Checks with BDK that `address` is a valid address on `BDKNetworkConfig.network`.
    static func validateAddress(_ address: String) throws {
        do {
            _ = try Address(address: address, network: BDKNetworkConfig.network)
        } catch AddressParseError.NetworkValidation {
            throw WalletImportError.addressForOtherNetwork
        } catch {
            throw WalletImportError.invalidAddress
        }
    }

    /// Checks that `key` is an extended public key for `BDKNetworkConfig.network` from
    /// which BDK can build the wallet's descriptors for `scriptType`.
    static func validateExtendedKey(_ key: String, scriptType: XpubScriptType) throws {
        let isMainnetKey = ["xpub", "ypub", "zpub"].contains { key.hasPrefix($0) }
        let isTestKey = ["tpub", "upub", "vpub"].contains { key.hasPrefix($0) }
        guard isMainnetKey || isTestKey else {
            throw WalletImportError.invalidExtendedKey
        }
        guard isMainnetKey == (BDKNetworkConfig.network == .bitcoin) else {
            throw WalletImportError.extendedKeyForOtherNetwork
        }

        let standardKey = convertToStandardKey(key)
        do {
            for branch in [0, 1] {
                _ = try Descriptor(
                    descriptor: scriptType.descriptor(forStandardKey: standardKey, branch: branch),
                    network: BDKNetworkConfig.network
                )
            }
        } catch {
            throw WalletImportError.invalidExtendedKey
        }
    }
}

// MARK: - Sync Logic

extension BDKWalletService {

    /// Decides whether to run a full scan or an incremental sync, executes it,
    /// and marks the full scan as completed in `UserDefaults` on success.
    func syncOrFullScan(
        _ bdkWallet: BitcoinDevKit.Wallet,
        persister: Persister,
        walletId: UUID,
        operation: BDKWalletQueue.Operation,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) throws {
        if Self.needsFullScan(for: walletId) {
            Log.print.info("[BDK] Starting full scan for wallet \(walletId.uuidString)")
            try performFullScan(bdkWallet, persister: persister, walletId: walletId, operation: operation, onProgress: onProgress)
            Self.markFullScanCompleted(for: walletId)
        } else {
            Log.print.info("[BDK] Starting incremental sync for wallet \(walletId.uuidString)")
            try performSync(bdkWallet, persister: persister, walletId: walletId, operation: operation, onProgress: onProgress)
        }
    }

    /// Runs a full BIP-84 wallet scan via the configured backend, reporting
    /// per-script progress to the console through `WalletFullScanScriptInspector`.
    /// Full scans report indeterminate progress (`nil`) since the total is unknown.
    /// Explicitly persists the update to SQLite so subsequent loads reflect the scan results.
    /// Stops before applying the update when the operation was cancelled during the scan.
    func performFullScan(
        _ bdkWallet: BitcoinDevKit.Wallet,
        persister: Persister,
        walletId: UUID,
        operation: BDKWalletQueue.Operation,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) throws {
        let inspector = WalletFullScanScriptInspector { count in
            Log.print.info("[FullScan] Wallet \(walletId.uuidString): \(count) scripts inspected")
            // Encode the running script count as a negative value so the caller can
            // distinguish a full-scan update from an incremental-sync progress fraction
            // (0.0–1.0) without changing the (Double?) -> Void callback signature.
            onProgress(-Double(count))
        }

        let request = try bdkWallet.startFullScan()
            .inspectSpksForAllKeychains(inspector: inspector)
            .build()

        let update: Update
        switch backend {
        case .esplora:
            let client = EsploraClient(url: backend.url)
            update = try client.fullScan(request: request, stopGap: 20, parallelRequests: 5)
        case .electrum:
            let client = try ElectrumClient(url: backend.url)
            update = try client.fullScan(request: request, stopGap: 20, batchSize: 5, fetchPrevTxouts: true)
        }

        try operation.checkCancellation()
        try bdkWallet.applyUpdate(update: update)
        let persisted = try bdkWallet.persist(persister: persister)
        Log.print.info("[FullScan] Wallet \(walletId.uuidString): full scan completed. Persisted: \(persisted)")
    }

    /// Runs an incremental sync against the configured backend using only the
    /// already-revealed script pubkeys, reporting determinate progress (0.0–1.0)
    /// through `WalletSyncScriptInspector`.
    /// Explicitly persists the update to SQLite so subsequent loads reflect the sync results.
    /// Stops before applying the update when the operation was cancelled during the sync.
    func performSync(
        _ bdkWallet: BitcoinDevKit.Wallet,
        persister: Persister,
        walletId: UUID,
        operation: BDKWalletQueue.Operation,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) throws {
        let inspector = WalletSyncScriptInspector { inspected, total in
            Log.print.info("[Sync] Wallet \(walletId.uuidString): \(inspected)/\(total) scripts checked")
            let fraction = total > 0 ? Double(inspected) / Double(total) : 0.0
            onProgress(fraction)
        }

        let request = try bdkWallet.startSyncWithRevealedSpks()
            .inspectSpks(inspector: inspector)
            .build()

        let update: Update
        switch backend {
        case .esplora:
            let client = EsploraClient(url: backend.url)
            update = try client.sync(request: request, parallelRequests: 5)
        case .electrum:
            let client = try ElectrumClient(url: backend.url)
            update = try client.sync(request: request, batchSize: 5, fetchPrevTxouts: true)
        }

        try operation.checkCancellation()
        try bdkWallet.applyUpdate(update: update)
        let persisted = try bdkWallet.persist(persister: persister)
        Log.print.info("[Sync] Wallet \(walletId.uuidString): incremental sync completed. Persisted: \(persisted)")
    }

    /// Identifies the wallet type (seed, xpub, or address) and delegates loading
    /// to the appropriate specialised method.
    ///
    /// - Seed wallets → `loadSeedWallet` (full HD with signing capability)
    /// - xpub/ypub/zpub/tpub/upub/vpub → `loadXpubWallet` (watch-only HD tracking)
    /// - Any other descriptor is a Bitcoin address → `loadAddressWallet` (single-address watch-only)
    func loadBDKWallet(for wallet: Wallet) throws -> (BitcoinDevKit.Wallet, Persister) {
        if wallet.hasSeedPhrase {
            return try loadSeedWallet(for: wallet)
        }

        if let descriptor = wallet.descriptor {
            if wallet.isAddressWallet {
                return try loadAddressWallet(for: wallet, address: descriptor)
            }
            return try loadXpubWallet(for: wallet, xpub: descriptor)
        }

        throw WalletServiceError.unknown("Unable to determine wallet type for \(wallet.id.uuidString).")
    }

    // MARK: - Seed wallet

    /// Loads (or, when its database holds no wallet yet, creates) a full HD wallet
    /// from a BIP-39 mnemonic phrase, read on demand with `seedPhrase(of:)`.
    func loadSeedWallet(for wallet: Wallet) throws -> (BitcoinDevKit.Wallet, Persister) {
        let mnemonic = try Mnemonic.fromString(mnemonic: try seedPhrase(of: wallet))
        let secretKey = DescriptorSecretKey(network: BDKNetworkConfig.network, mnemonic: mnemonic, password: nil)
        let externalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .external, network: BDKNetworkConfig.network)
        let internalDescriptor = Descriptor.newBip84(secretKey: secretKey, keychainKind: .internal, network: BDKNetworkConfig.network)

        return try loadOrCreateDualDescriptorWallet(
            walletId: wallet.id,
            externalDescriptor: externalDescriptor,
            internalDescriptor: internalDescriptor
        )
    }

    /// The wallet's seed phrase for the current operation only: the one a wallet being
    /// created or imported carries, otherwise the one stored in the Keychain. It is never
    /// kept once the operation ends.
    func seedPhrase(of wallet: Wallet) throws -> String {
        if let phrase = wallet.mnemonicPhrase {
            return phrase
        }
        guard let phrase = try secrets.string(forKey: WalletSecretKeys.mnemonic(for: wallet.id)) else {
            throw WalletServiceError.unknown("No seed phrase is stored for wallet \(wallet.id.uuidString).")
        }
        return phrase
    }

    // MARK: - Xpub wallet

    /// Loads (or creates) a watch-only HD wallet from an extended public key.
    ///
    /// BDK's miniscript parser only understands standard BIP-32 encoding
    /// (`xpub` for mainnet, `tpub` for testnet/signet), so SLIP-0132 keys
    /// are converted to the standard form first.
    ///
    /// The script comes from `XpubScriptType.resolved(forKey:chosen:)`:
    /// - `zpub` / `vpub` → `wpkh()` — BIP-84 (native segwit)
    /// - `ypub` / `upub` → `sh(wpkh())` — BIP-49 (nested segwit)
    /// - `xpub` / `tpub` → the type chosen at import: `wpkh()`, `sh(wpkh())`, `tr()` or
    ///   `pkh()`. Wallets imported before the choice existed stay `pkh()` — BIP-44 (legacy).
    func loadXpubWallet(for wallet: Wallet, xpub: String) throws -> (BitcoinDevKit.Wallet, Persister) {
        // Convert SLIP-0132 encoding to standard BIP-32 xpub/tpub for BDK compatibility.
        let standardKey = Self.convertToStandardKey(xpub)
        let scriptType = XpubScriptType.resolved(forKey: xpub, chosen: wallet.xpubScriptType)

        let externalDescriptor = try Descriptor(
            descriptor: scriptType.descriptor(forStandardKey: standardKey, branch: 0),
            network: BDKNetworkConfig.network
        )
        let internalDescriptor = try Descriptor(
            descriptor: scriptType.descriptor(forStandardKey: standardKey, branch: 1),
            network: BDKNetworkConfig.network
        )

        return try loadOrCreateDualDescriptorWallet(
            walletId: wallet.id,
            externalDescriptor: externalDescriptor,
            internalDescriptor: internalDescriptor
        )
    }

    // MARK: - Address wallet

    /// Loads (or, when its database holds no wallet yet, creates) a single-address
    /// watch-only wallet using the `addr()` descriptor.
    func loadAddressWallet(for wallet: Wallet, address: String) throws -> (BitcoinDevKit.Wallet, Persister) {
        let descriptor = try Descriptor(descriptor: "addr(\(address))", network: BDKNetworkConfig.network)

        let opened = try Self.openWalletDatabase(
            walletId: wallet.id,
            dbPath: Self.walletDatabasePath(for: wallet.id),
            load: { try BitcoinDevKit.Wallet.loadSingle(descriptor: descriptor, persister: $0) },
            create: {
                try BitcoinDevKit.Wallet.createSingle(descriptor: descriptor, network: BDKNetworkConfig.network, persister: $0)
            }
        )
        if opened.isNew {
            // addr() descriptors only support incremental sync, so mark
            // full scan as completed to prevent syncOrFullScan from attempting it.
            Self.markFullScanCompleted(for: wallet.id)
        }
        return (opened.wallet, opened.persister)
    }

    // MARK: - Shared dual-descriptor loader

    /// Loads the dual-descriptor wallet stored in SQLite, or creates one when the
    /// database does not exist yet or holds no wallet. A new wallet needs a full scan.
    ///
    /// - Parameter dbPath: Database location; defaults to the wallet's file in Documents.
    func loadOrCreateDualDescriptorWallet(
        walletId: UUID,
        externalDescriptor: Descriptor,
        internalDescriptor: Descriptor,
        dbPath: String? = nil
    ) throws -> (BitcoinDevKit.Wallet, Persister) {
        let opened = try Self.openWalletDatabase(
            walletId: walletId,
            dbPath: dbPath ?? Self.walletDatabasePath(for: walletId),
            load: {
                try BitcoinDevKit.Wallet.load(
                    descriptor: externalDescriptor,
                    changeDescriptor: internalDescriptor,
                    persister: $0
                )
            },
            create: {
                try BitcoinDevKit.Wallet(
                    descriptor: externalDescriptor,
                    changeDescriptor: internalDescriptor,
                    network: BDKNetworkConfig.network,
                    persister: $0
                )
            }
        )
        if opened.isNew {
            Self.resetFullScanFlag(for: walletId)
        }
        return (opened.wallet, opened.persister)
    }

    /// Opens the wallet database at `dbPath` and loads the wallet stored in it.
    ///
    /// A new wallet is created only when the file does not exist, or exists but holds
    /// no wallet (`LoadWithPersistError.CouldNotLoad`, e.g. after a crash right after
    /// the file was created). Every other failure — a busy database during a concurrent
    /// sync, an unreadable file, other descriptors — is thrown and the file is left
    /// alone: replacing it would silently lose the wallet's revealed-address state.
    static func openWalletDatabase(
        walletId: UUID,
        dbPath: String,
        load: (Persister) throws -> BitcoinDevKit.Wallet,
        create: (Persister) throws -> BitcoinDevKit.Wallet
    ) throws -> (wallet: BitcoinDevKit.Wallet, persister: Persister, isNew: Bool) {
        let databaseExists = FileManager.default.fileExists(atPath: dbPath)

        let persister: Persister
        do {
            persister = try Persister.newSqlite(path: dbPath)
        } catch {
            Log.print.error("[BDK] Wallet database could not be opened for \(walletId.uuidString): \(error.localizedDescription)")
            throw WalletServiceError.walletDatabaseUnavailable(error.localizedDescription)
        }
        // Also covers databases created before they were excluded.
        excludeFromBackup(databaseAtPath: dbPath)

        if databaseExists {
            do {
                let bdkWallet = try load(persister)
                Log.print.info("[BDK] Wallet loaded from SQLite: \(walletId.uuidString)")
                return (bdkWallet, persister, false)
            } catch LoadWithPersistError.CouldNotLoad {
                Log.print.warning("[BDK] Wallet database for \(walletId.uuidString) holds no wallet yet. Creating one.")
            } catch {
                Log.print.error("[BDK] Wallet load failed for \(walletId.uuidString): \(error.localizedDescription)")
                throw WalletServiceError.walletDatabaseUnavailable(error.localizedDescription)
            }
        }

        let bdkWallet = try create(persister)
        _ = try bdkWallet.persist(persister: persister)
        Log.print.info("[BDK] New wallet created and persisted: \(walletId.uuidString)")
        return (bdkWallet, persister, true)
    }

    // MARK: - Balance

    /// The wallet's balance split as `WalletBalance`: BDK's trusted spendable amount, and
    /// everything else it holds (untrusted pending and immature coins) as pending.
    static func walletBalance(of bdkWallet: BitcoinDevKit.Wallet) -> WalletBalance {
        let balance = bdkWallet.balance()
        let spendable = balance.trustedSpendable.toSat()
        let total = balance.total.toSat()
        return WalletBalance(spendableSats: spendable, pendingSats: total - min(total, spendable))
    }

    /// Unspent outputs that are not part of the spendable balance: unconfirmed outputs on
    /// the receive keychain, i.e. paid by someone else. The sender could still replace that
    /// transaction, which would invalidate a transaction spending them. Unconfirmed change
    /// (internal keychain) comes from the wallet's own transactions and stays spendable —
    /// the same rule as BDK's `trustedSpendable`.
    static func untrustedPendingOutpoints(of bdkWallet: BitcoinDevKit.Wallet) -> [OutPoint] {
        bdkWallet.listUnspent()
            .filter { output in
                guard case .unconfirmed = output.chainPosition else { return false }
                return output.keychain == .external
            }
            .map(\.outpoint)
    }

    /// Reads BDK's coin selection shortfall message
    /// (`"Insufficient funds: 0 BTC available of 0.00010042 BTC needed"`), or `nil` for any
    /// other coin selection error.
    static func insufficientFunds(fromCoinSelectionMessage message: String) -> (needed: UInt64, available: UInt64)? {
        let posix = Locale(identifier: "en_US_POSIX")
        guard let match = message.firstMatch(of: #/Insufficient funds: ([0-9.]+) BTC available of ([0-9.]+) BTC needed/#),
              let available = BitcoinAmount.parseBitcoin(String(match.1), locale: posix),
              let needed = BitcoinAmount.parseBitcoin(String(match.2), locale: posix) else {
            return nil
        }
        return (needed, available)
    }

    // MARK: - Broadcast checks

    /// Throws `WalletServiceError.staleTransaction` unless `tx` still pays the reviewed
    /// amount to the reviewed address and spends only coins the wallet still considers
    /// unspent — otherwise it would conflict with (or replace) another send.
    static func verify(
        _ tx: BitcoinDevKit.Transaction,
        matches prepared: PreparedTransaction,
        in bdkWallet: BitcoinDevKit.Wallet
    ) throws {
        let recipientScript = try Address(address: prepared.recipientAddress, network: BDKNetworkConfig.network)
            .scriptPubkey()
            .toBytes()
        let paysRecipient = tx.output().contains {
            $0.scriptPubkey.toBytes() == recipientScript && $0.value.toSat() == prepared.amountSats
        }

        let unspent = Set(bdkWallet.listUnspent().map { outpointKey($0.outpoint) })
        let spendsOnlyUnspentCoins = tx.input().allSatisfy { unspent.contains(outpointKey($0.previousOutput)) }

        guard paysRecipient, spendsOnlyUnspentCoins else {
            Log.print.warning("[BDK] Reviewed transaction is stale (paysRecipient: \(paysRecipient), inputsUnspent: \(spendsOnlyUnspentCoins))")
            throw WalletServiceError.staleTransaction
        }
    }

    private static func outpointKey(_ outpoint: OutPoint) -> String {
        "\(outpoint.txid.description):\(outpoint.vout)"
    }

    // MARK: - Broadcast bookkeeping

    /// Records a just-broadcast transaction in the local wallet as unconfirmed and persists it.
    ///
    /// Without this the spent UTXOs keep looking unspent until the next sync, so another
    /// send could select the same coins and conflict with (or replace) this transaction.
    /// Also persists the change address revealed by `TxBuilder`.
    ///
    /// Never throws: the transaction is already broadcast, so a persistence failure is
    /// only logged — the next sync picks the transaction up from the backend anyway.
    static func recordBroadcastTransaction(
        _ tx: BitcoinDevKit.Transaction,
        in bdkWallet: BitcoinDevKit.Wallet,
        persister: Persister,
        txid: String
    ) {
        let lastSeen = UInt64(Date().timeIntervalSince1970)
        bdkWallet.applyUnconfirmedTxs(unconfirmedTxs: [UnconfirmedTx(tx: tx, lastSeen: lastSeen)])
        do {
            _ = try bdkWallet.persist(persister: persister)
            Log.print.info("[BDK] Broadcast transaction recorded as unconfirmed: \(txid)")
        } catch {
            Log.print.error("[BDK] Transaction \(txid) was broadcast but the wallet could not be persisted: \(error.localizedDescription)")
        }
    }

    // MARK: - Transaction extraction

    /// Converts BDK canonical transactions into the app's `WalletTransaction` model.
    static func extractTransactions(from bdkWallet: BitcoinDevKit.Wallet) -> [WalletTransaction] {
        bdkWallet.transactions()
            .map { canonical -> WalletTransaction in
                let tx = canonical.transaction
                let txid = tx.computeTxid().description

                let sentReceived = bdkWallet.sentAndReceived(tx: tx)
                let netSats = Int64(sentReceived.received.toSat()) - Int64(sentReceived.sent.toSat())
                let valueBTC = Double(netSats) / 100_000_000.0

                let date: Date
                let isConfirmed: Bool
                switch canonical.chainPosition {
                case .confirmed(let blockTime, _):
                    date = Date(timeIntervalSince1970: TimeInterval(blockTime.confirmationTime))
                    isConfirmed = true
                case .unconfirmed:
                    date = .now
                    isConfirmed = false
                }

                return WalletTransaction(id: UUID(), address: txid, valueBTC: valueBTC, date: date, isConfirmed: isConfirmed)
            }
            .sorted { $0.date > $1.date }
    }

    // MARK: - Address wallet sync (mempool.space API)

    /// Fetches balance and transactions for a single-address wallet using
    /// the mempool.space REST API instead of BDK sync.
    ///
    /// The balance is derived from the address stats (funded − spent for both
    /// confirmed and mempool UTXOs): unconfirmed outgoing payments already reduce the
    /// spendable part, unconfirmed incoming ones are pending. Transactions are mapped
    /// from the API response into the app's `WalletTransaction` model.
    static func syncAddressWallet(
        address: String,
        api: MempoolSpaceAPIProtocol = MempoolSpaceAPI.shared
    ) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        async let infoTask = api.fetchAddressInfo(address: address)
        async let txsTask = api.fetchAddressTransactions(address: address)

        let info = try await infoTask
        let apiTxs = try await txsTask

        // Balance = total funded − total spent (chain + mempool).
        let chainBalance = info.chainStats.fundedTxoSum - info.chainStats.spentTxoSum
        let mempoolBalance = info.mempoolStats.fundedTxoSum - info.mempoolStats.spentTxoSum
        let balance = WalletBalance(
            spendableSats: UInt64(max(0, chainBalance + min(0, mempoolBalance))),
            pendingSats: UInt64(max(0, mempoolBalance))
        )

        // Map API transactions to the app's WalletTransaction model.
        let transactions: [WalletTransaction] = apiTxs.map { tx in
            let received = tx.vout
                .filter { $0.scriptpubkeyAddress == address }
                .reduce(Int64(0)) { $0 + $1.value }

            let sent = tx.vin
                .compactMap { $0.prevout }
                .filter { $0.scriptpubkeyAddress == address }
                .reduce(Int64(0)) { $0 + $1.value }

            let netSats = received - sent
            let valueBTC = Double(netSats) / 100_000_000.0

            let date: Date
            if let blockTime = tx.status.blockTime {
                date = Date(timeIntervalSince1970: TimeInterval(blockTime))
            } else {
                date = .now
            }

            return WalletTransaction(
                id: UUID(),
                address: tx.txid,
                valueBTC: valueBTC,
                date: date,
                isConfirmed: tx.status.confirmed
            )
        }
        .sorted { $0.date > $1.date }

        Log.print.info("[Mempool API] Address \(address): balance = \(balance.totalSats) sats (\(balance.pendingSats) pending), \(transactions.count) txs")
        return (balance, transactions)
    }

    // MARK: - Full-scan state (UserDefaults)

    /// UserDefaults key prefix scoped to the active network so that
    /// signet and mainnet full-scan states never collide.
    private static var fullScanKeyPrefix: String {
        "bdk_full_scan_\(NetworkConfig.networkName)_"
    }

    /// Returns `true` when the wallet has never completed a full scan.
    /// Defaults to `true` for wallets not yet tracked in `UserDefaults`.
    static func needsFullScan(for walletId: UUID) -> Bool {
        !UserDefaults.standard.bool(forKey: "\(fullScanKeyPrefix)\(walletId.uuidString)")
    }

    /// Persists the fact that the given wallet has completed its initial full scan.
    ///
    /// Written synchronously (`UserDefaults` is thread-safe) so the very next
    /// `needsFullScan` call already sees it.
    static func markFullScanCompleted(for walletId: UUID) {
        UserDefaults.standard.set(true, forKey: "\(fullScanKeyPrefix)\(walletId.uuidString)")
        Log.print.info("[BDK] Full scan state saved for wallet \(walletId.uuidString)")
    }

    /// Resets the full-scan flag so the next sync performs a full scan.
    ///
    /// Written synchronously, so a sync that starts right after this call cannot read
    /// a stale "full scan done" and run an incremental sync on a fresh wallet.
    static func resetFullScanFlag(for walletId: UUID) {
        UserDefaults.standard.removeObject(forKey: "\(fullScanKeyPrefix)\(walletId.uuidString)")
        Log.print.info("[BDK] Full scan flag reset for wallet \(walletId.uuidString)")
    }

    // MARK: - Database files

    /// The wallet database and the files SQLite may keep next to it.
    static func databaseFiles(atPath dbPath: String) -> [URL] {
        ["", "-wal", "-shm", "-journal"].map { URL(fileURLWithPath: dbPath + $0) }
    }

    /// Excludes the wallet database files from iCloud and computer backups: they hold the
    /// wallet's descriptors — its extended public keys — and full transaction history,
    /// and a sync rebuilds them.
    static func excludeFromBackup(databaseAtPath dbPath: String) {
        for var url in databaseFiles(atPath: dbPath) where FileManager.default.fileExists(atPath: url.path) {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            do {
                try url.setResourceValues(values)
            } catch {
                Log.print.warning("[BDK] Could not exclude \(url.lastPathComponent) from backups: \(error.localizedDescription)")
            }
        }
    }

    /// Deletes the wallet database and its SQLite side files. Missing files are skipped.
    static func removeWalletDatabase(atPath dbPath: String) throws {
        for url in databaseFiles(atPath: dbPath) where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Returns the SQLite database path for the given wallet UUID,
    /// scoped to the active network (signet vs mainnet).
    static func walletDatabasePath(for id: UUID) -> String {
        let documentsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return documentsDir.appendingPathComponent("wallet_\(id.uuidString)_\(NetworkConfig.networkName).sqlite").path
    }

    // MARK: - SLIP-0132 → BIP-32 conversion

    /// Converts a SLIP-0132 extended public key to standard BIP-32 encoding.
    ///
    /// - Mainnet: `zpub`/`ypub` → `xpub` (version bytes `0x0488B21E`)
    /// - Signet/Testnet: `vpub`/`upub` → `tpub` (version bytes `0x043587CF`)
    ///
    /// Returns the key unchanged if it already uses a standard prefix (`xpub`/`tpub`).
    /// BDK's miniscript parser only recognises `xpub`/`tpub`, so this conversion
    /// is required before constructing descriptors.
    static func convertToStandardKey(_ key: String) -> String {
        let targetVersion: [UInt8]

        if key.hasPrefix("zpub") || key.hasPrefix("ypub") {
            // Mainnet SLIP-0132 → xpub
            targetVersion = [0x04, 0x88, 0xB2, 0x1E]
        } else if key.hasPrefix("vpub") || key.hasPrefix("upub") {
            // Signet/Testnet SLIP-0132 → tpub
            targetVersion = [0x04, 0x35, 0x87, 0xCF]
        } else {
            // Already standard (xpub/tpub) or unknown — return unchanged.
            return key
        }

        guard var payload = base58CheckDecode(key) else {
            Log.print.warning("[BDK] Failed to Base58Check-decode key: \(key.prefix(8))…")
            return key
        }

        payload[0] = targetVersion[0]
        payload[1] = targetVersion[1]
        payload[2] = targetVersion[2]
        payload[3] = targetVersion[3]

        return base58CheckEncode(payload)
    }

    // MARK: - Base58Check codec

    private static let base58Alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")

    /// Double-SHA256 convenience.
    private static func doubleSHA256(_ data: [UInt8]) -> [UInt8] {
        let first  = Data(SHA256.hash(data: data))
        let second = Data(SHA256.hash(data: first))
        return Array(second)
    }

    /// Decodes a Base58Check-encoded string, verifies the checksum, and returns
    /// the payload **without** the trailing 4-byte checksum.
    private static func base58CheckDecode(_ string: String) -> [UInt8]? {
        // Count leading '1' characters (each represents a 0x00 byte).
        var leadingZeros = 0
        for ch in string { if ch == "1" { leadingZeros += 1 } else { break } }

        // Convert base58 string → big integer stored in a byte array.
        var result: [UInt8] = [0]
        for char in string {
            guard let digitIndex = base58Alphabet.firstIndex(of: char) else { return nil }
            var carry = digitIndex
            for j in stride(from: result.count - 1, through: 0, by: -1) {
                carry += Int(result[j]) * 58
                result[j] = UInt8(carry & 0xFF)
                carry >>= 8
            }
            while carry > 0 {
                result.insert(UInt8(carry & 0xFF), at: 0)
                carry >>= 8
            }
        }

        let bytes = [UInt8](repeating: 0, count: leadingZeros) + result
        guard bytes.count >= 4 else { return nil }

        let payload  = Array(bytes[0 ..< bytes.count - 4])
        let checksum = Array(bytes[bytes.count - 4 ..< bytes.count])
        let expected = Array(doubleSHA256(payload).prefix(4))
        guard checksum == expected else { return nil }

        return payload
    }

    /// Base58Check-encodes a payload (appends a 4-byte double-SHA256 checksum).
    private static func base58CheckEncode(_ payload: [UInt8]) -> String {
        let checksum = Array(doubleSHA256(payload).prefix(4))
        let bytes = payload + checksum

        // Count leading zero bytes (each becomes a '1' in base58).
        var leadingZeros = 0
        for b in bytes { if b == 0 { leadingZeros += 1 } else { break } }

        // Encode big integer → base58.
        var digits: [Character] = []
        var num = bytes
        while !num.allSatisfy({ $0 == 0 }) {
            var remainder = 0
            var quotient: [UInt8] = []
            for byte in num {
                let acc = remainder * 256 + Int(byte)
                let digit = acc / 58
                remainder = acc % 58
                if !quotient.isEmpty || digit > 0 {
                    quotient.append(UInt8(digit))
                }
            }
            digits.append(base58Alphabet[remainder])
            num = quotient.isEmpty ? [0] : quotient
        }

        let prefix = String(repeating: "1", count: leadingZeros)
        return prefix + String(digits.reversed())
    }
}
