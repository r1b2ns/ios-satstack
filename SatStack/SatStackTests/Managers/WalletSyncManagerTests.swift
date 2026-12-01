import Combine
import XCTest
@testable import SatStack

/// Covers how `WalletSyncManager` avoids running two syncs of the same wallet, what it
/// publishes when a sync is cancelled, and that progress arriving after a sync ended
/// cannot mark the wallet as syncing again.
@MainActor
final class WalletSyncManagerTests: XCTestCase {

    // MARK: - Fixtures

    private var service: GatedWalletService!
    private var sut: WalletSyncManager!
    private var events: [WalletSyncEvent] = []
    private var cancellables = Set<AnyCancellable>()

    private let wallet = Wallet(id: UUID(), name: "Savings", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubExample")

    override func setUp() {
        super.setUp()
        let service = GatedWalletService()
        self.service = service
        sut = WalletSyncManager(walletServiceFactory: { service }, detailSyncService: service, cooldownInterval: 0)
        sut.syncEvents
            .sink { [weak self] in self?.events.append($0) }
            .store(in: &cancellables)
    }

    override func tearDown() {
        service.release()
        cancellables.removeAll()
        events = []
        sut = nil
        service = nil
        super.tearDown()
    }

    // MARK: - De-duplication

    func test_syncSelectedWallet_whileItsDetailSyncRuns_doesNotStartAnother() async throws {
        let first = Task { await sut.syncSelectedWallet(wallet) }
        try await waitUntil { self.service.syncCallCount == 1 }

        await sut.syncSelectedWallet(wallet)

        XCTAssertTrue(events.contains { $0.isAlreadySyncing(wallet.id) })
        service.release()
        await first.value
        XCTAssertEqual(service.syncCallCount, 1)
    }

    func test_syncSelectedWallet_whileInABatch_doesNotStartAnother() async throws {
        let other = Wallet(id: UUID(), name: "Other", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubOther")
        let batch = Task { await sut.syncAllWallets([other, wallet]) }
        try await waitUntil { self.service.syncCallCount == 1 }

        // `wallet` is still queued behind `other`.
        await sut.syncSelectedWallet(wallet)

        XCTAssertTrue(events.contains { $0.isAlreadySyncing(wallet.id) })
        service.release()
        await batch.value
        XCTAssertEqual(service.syncCallCount, 2)
    }

    func test_syncAllWallets_skipsAWalletWhoseDetailSyncRuns() async throws {
        let detail = Task { await sut.syncSelectedWallet(wallet) }
        try await waitUntil { self.service.syncCallCount == 1 }

        let batch = Task { await sut.syncAllWallets([wallet]) }
        service.release()
        await batch.value
        await detail.value

        XCTAssertEqual(service.syncCallCount, 1)
    }

    func test_syncSelectedWallet_afterThePreviousSyncEnded_syncsAgain() async throws {
        service.release()

        await sut.syncSelectedWallet(wallet)
        await sut.syncSelectedWallet(wallet)

        XCTAssertEqual(service.syncCallCount, 2)
        XCTAssertFalse(events.contains { $0.isAlreadySyncing(wallet.id) })
    }

    // MARK: - Cancellation

    func test_cancelSync_whileSyncing_publishesNoResult() async throws {
        let detail = Task { await sut.syncSelectedWallet(wallet) }
        try await waitUntil { self.service.syncCallCount == 1 }

        sut.cancelSync(for: wallet.id)
        service.release()
        await detail.value

        XCTAssertFalse(events.contains { $0.isSynced(wallet.id) })
        XCTAssertFalse(events.contains { $0.isSelectedWalletSynced(wallet.id) })
    }

    func test_cancelSync_whileQueued_skipsTheWallet() async throws {
        let other = Wallet(id: UUID(), name: "Other", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubOther")
        let batch = Task { await sut.syncAllWallets([other, wallet]) }
        try await waitUntil { self.service.syncCallCount == 1 }

        sut.cancelSync(for: wallet.id)
        service.release()
        await batch.value

        XCTAssertEqual(service.syncCallCount, 1)
        XCTAssertFalse(events.contains { $0.isSynced(wallet.id) })
    }

    // MARK: - Late progress

    func test_progressWhileSyncing_isPublished() async throws {
        service.progressDuringSync = 0.5
        let detail = Task { await sut.syncSelectedWallet(wallet) }

        try await waitUntil { self.events.contains { $0.isSyncing(self.wallet.id, progress: 0.5) } }
        service.release()
        await detail.value

        XCTAssertEqual(lastSyncState(of: wallet.id), .synced)
    }

    func test_progressArrivingAfterTheSyncEnded_leavesTheWalletSynced() async throws {
        service.progressAfterSync = 0.5
        service.release()

        await sut.syncSelectedWallet(wallet)
        try await waitUntil { self.service.lateProgressDelivered }
        // Let any main-actor work scheduled by the late callback run.
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertEqual(lastSyncState(of: wallet.id), .synced)
        XCTAssertFalse(events.contains { $0.isSyncing(wallet.id, progress: 0.5) })
    }

    func test_progressOfACancelledSync_isIgnored() async throws {
        service.progressAfterSync = 0.5
        let detail = Task { await sut.syncSelectedWallet(wallet) }
        try await waitUntil { self.service.syncCallCount == 1 }

        sut.cancelSync(for: wallet.id)
        service.release()
        await detail.value
        try await waitUntil { self.service.lateProgressDelivered }
        try await Task.sleep(nanoseconds: 50_000_000)

        XCTAssertFalse(events.contains { $0.isSyncing(wallet.id, progress: 0.5) })
    }

    // MARK: - Helpers

    /// The state of the last `.syncStateChanged` event published for the wallet.
    private func lastSyncState(of id: UUID) -> WalletSyncState? {
        for event in events.reversed() {
            if case .syncStateChanged(let walletId, let state) = event, walletId == id {
                return state
            }
        }
        return nil
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<500 where !condition() {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition(), "Timed out")
    }
}

// MARK: - Event matching

private extension WalletSyncEvent {

    func isAlreadySyncing(_ id: UUID) -> Bool {
        if case .alreadySyncing(let walletId) = self { return walletId == id }
        return false
    }

    func isSyncing(_ id: UUID, progress: Double) -> Bool {
        if case .syncStateChanged(let walletId, .syncing(let value)) = self { return walletId == id && value == progress }
        return false
    }

    func isSynced(_ id: UUID) -> Bool {
        if case .syncStateChanged(let walletId, .synced) = self { return walletId == id }
        return false
    }

    func isSelectedWalletSynced(_ id: UUID) -> Bool {
        if case .selectedWalletSynced(let walletId, _, _) = self { return walletId == id }
        return false
    }
}

// MARK: - GatedWalletService

/// `WalletServiceProtocol` double whose syncs and full scans wait until `release()` is
/// called, so a test can act while a sync is in flight. Everything else delegates to
/// `MockWalletService`.
final class GatedWalletService: WalletServiceProtocol, @unchecked Sendable {

    private let lock = NSLock()
    private var isReleased = false
    private var syncCalls = 0
    private var lateProgressSent = false
    private let mock = MockWalletService()

    /// Returned by every sync.
    static let balance = WalletBalance(spendableSats: 1_000, pendingSats: 0)

    /// Reported by `syncWallet` as soon as it starts, before waiting for `release()`.
    var progressDuringSync: Double?

    /// Reported by `syncWallet` shortly after it returned, like BDK's script inspector
    /// does for small wallets.
    var progressAfterSync: Double?

    /// Number of `syncWallet` and `fullScanWallet` calls so far.
    var syncCallCount: Int { lock.withLock { syncCalls } }

    /// True once `progressAfterSync` was reported.
    var lateProgressDelivered: Bool { lock.withLock { lateProgressSent } }

    /// Lets every waiting and future sync finish.
    func release() {
        lock.withLock { isReleased = true }
    }

    private func waitForRelease() async {
        lock.withLock { syncCalls += 1 }
        while !lock.withLock({ isReleased }) {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func createNewWallet() async throws -> WalletCreationResult {
        try await mock.createNewWallet()
    }

    func importWallet(from source: WalletImportSource) async throws -> Wallet {
        try await mock.importWallet(from: source)
    }

    func fetchWalletBalance(for wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> WalletBalance {
        await waitForRelease()
        return Self.balance
    }

    func fetchWalletTransactions(for wallet: Wallet) async throws -> [WalletTransaction] {
        []
    }

    func syncWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        if let progressDuringSync {
            onProgress(progressDuringSync)
        }
        await waitForRelease()
        if let progressAfterSync {
            Task.detached { [self] in
                try? await Task.sleep(nanoseconds: 20_000_000)
                onProgress(progressAfterSync)
                lock.withLock { lateProgressSent = true }
            }
        }
        return (Self.balance, [])
    }

    func fullScanWallet(_ wallet: Wallet, onProgress: @escaping @Sendable (Double?) -> Void) async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        await waitForRelease()
        return (Self.balance, [])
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
