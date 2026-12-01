import Foundation
@testable import SatStack

/// `WalletServiceProtocol` test double.
///
/// Every method not configured below delegates to `MockWalletService`. The send methods
/// record their arguments and return `prepareResult` / `broadcastResult`, the latter
/// optionally after `broadcastDelayNanoseconds` so tests can exercise re-entrancy.
/// `importWallet` records its source and returns `importResult` when set.
final class SpyWalletService: WalletServiceProtocol {

    // MARK: - Configuration

    /// Value returned (or error thrown) by `importWallet`. `nil` delegates to `MockWalletService`.
    var importResult: Result<Wallet, Error>?

    /// Value returned (or error thrown) by `createNewWallet`. `nil` delegates to `MockWalletService`.
    var createResult: Result<WalletCreationResult, Error>?

    /// Value returned (or error thrown) by `getReceiveAddress`. `nil` delegates to `MockWalletService`.
    var receiveAddressResult: Result<String, Error>?

    /// Value returned (or error thrown) by `prepareTransaction`.
    /// `nil` builds a 141 vB transaction paying exactly the requested rate.
    var prepareResult: Result<PreparedTransaction, Error>?

    /// Value returned (or error thrown) by `signAndBroadcast`.
    var broadcastResult: Result<String, Error> = .success("spy_txid")

    /// Suspension applied inside `signAndBroadcast` before it returns.
    var broadcastDelayNanoseconds: UInt64 = 0

    // MARK: - Capture

    struct PrepareCall: Equatable {
        let walletId: UUID
        let address: String
        let amountSats: UInt64
        let feeRateSatVB: UInt64
    }

    /// Arguments of every `prepareTransaction` call, in order.
    private(set) var prepareCalls: [PrepareCall] = []

    /// Every transaction handed to `signAndBroadcast`, in order.
    private(set) var broadcastCalls: [PreparedTransaction] = []

    /// Every source handed to `importWallet`, in order.
    private(set) var importSources: [WalletImportSource] = []

    /// Every wallet whose data `deleteWalletData` was asked to delete, in order.
    private(set) var deletedWalletDataIds: [UUID] = []

    private let mock = MockWalletService()

    // MARK: - WalletServiceProtocol

    func createNewWallet() async throws -> WalletCreationResult {
        if let createResult {
            return try createResult.get()
        }
        return try await mock.createNewWallet()
    }

    func importWallet(from source: WalletImportSource) async throws -> Wallet {
        importSources.append(source)
        if let importResult {
            return try importResult.get()
        }
        return try await mock.importWallet(from: source)
    }

    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> WalletBalance {
        try await mock.fetchWalletBalance(for: wallet, onProgress: onProgress)
    }

    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction] {
        try await mock.fetchWalletTransactions(for: wallet)
    }

    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await mock.syncWallet(wallet, onProgress: onProgress)
    }

    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await mock.fullScanWallet(wallet, onProgress: onProgress)
    }

    func getReceiveAddress(for wallet: Wallet) async throws -> String {
        if let receiveAddressResult {
            return try receiveAddressResult.get()
        }
        return try await mock.getReceiveAddress(for: wallet)
    }

    func prepareTransaction(
        from wallet: Wallet,
        to address: String,
        amountSats: UInt64,
        feeRateSatVB: UInt64
    ) async throws -> PreparedTransaction {
        prepareCalls.append(PrepareCall(
            walletId: wallet.id,
            address: address,
            amountSats: amountSats,
            feeRateSatVB: feeRateSatVB
        ))
        if let prepareResult {
            return try prepareResult.get()
        }
        return PreparedTransaction(
            walletId: wallet.id,
            recipientAddress: address,
            amountSats: amountSats,
            feeSats: feeRateSatVB * 141,
            vsize: 141,
            requestedFeeRateSatVB: feeRateSatVB,
            psbtBase64: "spy_psbt"
        )
    }

    func signAndBroadcast(_ transaction: PreparedTransaction, from wallet: Wallet) async throws -> String {
        broadcastCalls.append(transaction)
        if broadcastDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: broadcastDelayNanoseconds)
        }
        return try broadcastResult.get()
    }

    func fetchWalletBackup(for wallet: Wallet) async throws -> WalletBackup {
        try await mock.fetchWalletBackup(for: wallet)
    }

    func deleteWalletData(for walletId: UUID) async throws {
        deletedWalletDataIds.append(walletId)
    }
}

/// `LiveActivityManaging` stub that never touches ActivityKit.
final class StubLiveActivityManager: LiveActivityManaging {

    /// The push token `start(txId:)` returns; empty means no Live Activity was started.
    var activityToken = ""

    private(set) var startedTxIds: [String] = []

    func start(txId: String) async -> String {
        startedTxIds.append(txId)
        return activityToken
    }

    func update(with response: WatchTransactionResponse) async {}

    func end(txId: String) async {}
}
