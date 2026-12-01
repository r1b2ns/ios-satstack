import XCTest
@testable import SatStack

/// Covers the work of the background wallet sync: every stored wallet whose keys can be
/// read is synced through the sync manager, each result is saved, and one wallet's
/// failure does not stop the others.
@MainActor
final class BackgroundSyncManagerTests: XCTestCase {

    // MARK: - Fixtures

    private var storage: InMemoryPersistentStorage!
    private var secrets: InMemorySecretStorage!
    private var service: ScriptedSyncWalletService!

    private let savings = Wallet(id: UUID(), name: "Savings", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubSavings")
    private let spending = Wallet(id: UUID(), name: "Spending", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubSpending")

    override func setUp() async throws {
        try await super.setUp()
        storage = InMemoryPersistentStorage()
        secrets = InMemorySecretStorage()
        service = ScriptedSyncWalletService()
        for wallet in [savings, spending] {
            try await storage.save(wallet, id: wallet.id.uuidString)
            secrets.values[WalletSecretKeys.descriptor(for: wallet.id)] = wallet.descriptor
        }
    }

    override func tearDown() async throws {
        storage = nil
        secrets = nil
        service = nil
        try await super.tearDown()
    }

    private func makeSUT(isProtectedDataAvailable: Bool = true) -> BackgroundSyncManager {
        let service = self.service!
        let storage = self.storage!
        return BackgroundSyncManager(
            syncManager: WalletSyncManager(walletServiceFactory: { service }, detailSyncService: service, cooldownInterval: 0),
            storage: { storage },
            secrets: secrets,
            isProtectedDataAvailable: { isProtectedDataAvailable },
            observesAppLifecycle: false
        )
    }

    private func storedWallet(_ id: UUID) async throws -> Wallet? {
        try await storage.fetch(Wallet.self, id: id.uuidString)
    }

    // MARK: - Tests

    func test_performBackgroundSync_syncsEveryWalletAndSavesTheResults() async throws {
        let success = await makeSUT().performBackgroundSync()

        XCTAssertTrue(success)
        XCTAssertEqual(Set(service.syncedWalletIds), [savings.id, spending.id])
        let saved = try await storedWallet(savings.id)
        XCTAssertEqual(saved?.balanceSats, ScriptedSyncWalletService.balance.totalSats)
        XCTAssertEqual(saved?.pendingSats, ScriptedSyncWalletService.balance.pendingSats)
        let transactions = try await storage.fetch(
            WalletTransactionList.self,
            id: WalletTransactionList.storageId(for: savings.id)
        )
        XCTAssertEqual(transactions?.transactions.count, WalletTransaction.mocked.count)
    }

    func test_performBackgroundSync_oneWalletFails_theOthersAreStillSaved() async throws {
        service.failingWalletIds = [savings.id]

        let success = await makeSUT().performBackgroundSync()

        XCTAssertFalse(success)
        XCTAssertEqual(Set(service.syncedWalletIds), [savings.id, spending.id])
        let failed = try await storedWallet(savings.id)
        let synced = try await storedWallet(spending.id)
        XCTAssertEqual(failed?.balanceSats, 0)
        XCTAssertEqual(synced?.balanceSats, ScriptedSyncWalletService.balance.totalSats)
    }

    func test_performBackgroundSync_deviceLocked_syncsNothing() async throws {
        let success = await makeSUT(isProtectedDataAvailable: false).performBackgroundSync()

        XCTAssertFalse(success)
        XCTAssertTrue(service.syncedWalletIds.isEmpty)
    }

    func test_performBackgroundSync_walletWithoutKeys_isSkipped() async throws {
        secrets.values[WalletSecretKeys.descriptor(for: spending.id)] = nil

        let success = await makeSUT().performBackgroundSync()

        XCTAssertTrue(success)
        XCTAssertEqual(service.syncedWalletIds, [savings.id])
    }
}

// MARK: - ScriptedSyncWalletService

/// `WalletServiceProtocol` double whose syncs return `balance` and the mocked transactions,
/// or fail for `failingWalletIds`. Everything else delegates to `MockWalletService`.
final class ScriptedSyncWalletService: WalletServiceProtocol, @unchecked Sendable {

    static let balance = WalletBalance(spendableSats: 50_000, pendingSats: 2_000)

    /// Wallets whose sync throws.
    var failingWalletIds: Set<UUID> = []

    private let lock = NSLock()
    private var synced: [UUID] = []
    private let mock = MockWalletService()

    /// Every wallet `syncWallet` was called for, in order.
    var syncedWalletIds: [UUID] { lock.withLock { synced } }

    func createNewWallet() async throws -> WalletCreationResult {
        try await mock.createNewWallet()
    }

    func importWallet(from source: WalletImportSource) async throws -> Wallet {
        try await mock.importWallet(from: source)
    }

    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> WalletBalance {
        try await syncWallet(wallet, onProgress: onProgress).balance
    }

    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction] {
        try await syncWallet(wallet, onProgress: { _ in }).transactions
    }

    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        lock.withLock { synced.append(wallet.id) }
        if failingWalletIds.contains(wallet.id) {
            throw WalletServiceError.unknown("Server unreachable")
        }
        return (Self.balance, WalletTransaction.mocked)
    }

    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await syncWallet(wallet, onProgress: onProgress)
    }

    func getReceiveAddress(for wallet: Wallet) async throws -> String {
        try await mock.getReceiveAddress(for: wallet)
    }

    func prepareTransaction(from wallet: Wallet, to address: String, amountSats: UInt64, feeRateSatVB: UInt64) async throws -> PreparedTransaction {
        try await mock.prepareTransaction(from: wallet, to: address, amountSats: amountSats, feeRateSatVB: feeRateSatVB)
    }

    func signAndBroadcast(_ transaction: PreparedTransaction, from wallet: Wallet) async throws -> String {
        try await mock.signAndBroadcast(transaction, from: wallet)
    }

    func fetchWalletBackup(for wallet: Wallet) async throws -> WalletBackup {
        try await mock.fetchWalletBackup(for: wallet)
    }

    func deleteWalletData(for walletId: UUID) async throws {
        try await mock.deleteWalletData(for: walletId)
    }
}
