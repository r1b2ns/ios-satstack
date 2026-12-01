import Foundation
@testable import SatStack

/// `WalletServiceProtocol` test double for the send flow.
///
/// Every non-send method delegates to `MockWalletService`; the send method records
/// its arguments and returns `broadcastResult`, optionally after `broadcastDelay`
/// so tests can exercise re-entrancy.
final class SpyWalletService: WalletServiceProtocol {

    // MARK: - Configuration

    /// Value returned (or error thrown) by `broadcastTransaction`.
    var broadcastResult: Result<String, Error> = .success("spy_txid")

    /// Suspension applied inside `broadcastTransaction` before it returns.
    var broadcastDelayNanoseconds: UInt64 = 0

    // MARK: - Capture

    struct BroadcastCall: Equatable {
        let walletId: UUID
        let address: String
        let amountSats: UInt64
        let feeRateSatVB: UInt64
    }

    /// Arguments of every `broadcastTransaction` call, in order.
    private(set) var broadcastCalls: [BroadcastCall] = []

    private let mock = MockWalletService()

    // MARK: - WalletServiceProtocol

    func createNewWallet() async throws -> WalletCreationResult {
        try await mock.createNewWallet()
    }

    func importWallet(from source: WalletImportSource) async throws -> Wallet {
        try await mock.importWallet(from: source)
    }

    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> UInt64 {
        try await mock.fetchWalletBalance(for: wallet, onProgress: onProgress)
    }

    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction] {
        try await mock.fetchWalletTransactions(for: wallet)
    }

    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: UInt64, transactions: [WalletTransaction]) {
        try await mock.syncWallet(wallet, onProgress: onProgress)
    }

    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: UInt64, transactions: [WalletTransaction]) {
        try await mock.fullScanWallet(wallet, onProgress: onProgress)
    }

    func getReceiveAddress(for wallet: Wallet) async throws -> String {
        try await mock.getReceiveAddress(for: wallet)
    }

    func broadcastTransaction(
        from wallet: Wallet,
        to address: String,
        amountSats: UInt64,
        feeRateSatVB: UInt64
    ) async throws -> String {
        broadcastCalls.append(BroadcastCall(
            walletId: wallet.id,
            address: address,
            amountSats: amountSats,
            feeRateSatVB: feeRateSatVB
        ))
        if broadcastDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: broadcastDelayNanoseconds)
        }
        return try broadcastResult.get()
    }

    func fetchWalletBackup(for wallet: Wallet) async throws -> WalletBackup {
        try await mock.fetchWalletBackup(for: wallet)
    }
}

/// `LiveActivityManaging` stub that never touches ActivityKit.
final class StubLiveActivityManager: LiveActivityManaging {

    private(set) var startedTxIds: [String] = []

    func start(txId: String) async -> String {
        startedTxIds.append(txId)
        return ""
    }

    func update(with response: WatchTransactionResponse) async {}

    func end(txId: String) async {}
}
