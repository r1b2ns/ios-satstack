import SwiftData
import UserNotifications
import XCTest
@testable import SatStack

/// Covers the transaction list refresh (awaited end to end, reusing one chain tip
/// height for every confirmation count), the awaited deletion, and the notification
/// permission asked for before a transaction is watched.
@MainActor
final class TransactionListViewModelTests: XCTestCase {

    // MARK: - Doubles

    /// `MempoolSpaceAPIProtocol` stub for the two endpoints the list uses.
    /// Thread-safe: the list refreshes transactions concurrently.
    private final class StubMempoolSpaceAPI: MempoolSpaceAPIProtocol {

        struct Unexpected: Error {}

        private let lock = NSLock()
        private var _tipHeightCalls = 0
        private var _transactionCalls: [String] = []

        var tipHeightResult: Result<Int, Error> = .success(100)
        var transactions: [String: Result<MempoolTransactionResponse, Error>] = [:]
        var delayNanoseconds: UInt64 = 0

        var tipHeightCalls: Int { lock.withLock { _tipHeightCalls } }
        var transactionCalls: [String] { lock.withLock { _transactionCalls } }

        func fetchBlockTipHeight() async throws -> Int {
            lock.withLock { _tipHeightCalls += 1 }
            return try tipHeightResult.get()
        }

        func fetchTransaction(txId: String) async throws -> MempoolTransactionResponse {
            lock.withLock { _transactionCalls.append(txId) }
            if delayNanoseconds > 0 {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard let result = transactions[txId] else { throw HTTPError.internalServerError }
            return try result.get()
        }

        func fetchPrices() async throws -> PricesResponse { throw Unexpected() }
        func fetchDifficultyAdjustment() async throws -> DifficultyAdjustmentResponse { throw Unexpected() }
        func fetchBlock(hash: String) async throws -> BlockResponse { throw Unexpected() }
        func fetchRecommendedFees() async throws -> RecommendedFeesResponse { throw Unexpected() }
        func fetchAddressInfo(address: String) async throws -> AddressInfoResponse { throw Unexpected() }
        func fetchAddressTransactions(address: String) async throws -> [AddressTransactionResponse] { throw Unexpected() }
    }

    // MARK: - Constants

    private static let txA = String(repeating: "a", count: 64)
    private static let txB = String(repeating: "b", count: 64)
    private static let txC = String(repeating: "c", count: 64)

    // MARK: - Dependencies

    private var api: StubMempoolSpaceAPI!
    private var storage: SwiftDataStorable!
    private var container: ModelContainer!

    override func setUpWithError() throws {
        try super.setUpWithError()
        api = StubMempoolSpaceAPI()
        container = try ModelContainer(
            for: PersistedItem.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        storage = SwiftDataStorable(modelContainer: container)
    }

    override func tearDown() {
        api = nil
        storage = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT() -> TransactionListViewModel {
        TransactionListViewModel(storage: storage, mempoolSpaceAPI: api)
    }

    private func save(_ txIds: [String], status: TransactionStatus = .pending, confirmations: Int = 0) async throws {
        for txId in txIds {
            let saved = WatchTransactionResponse(
                confirmations: confirmations, status: status, txId: txId, valueBtc: nil,
                feeSats: nil, estimatedMinutes: nil, senderAddress: nil, blockPosition: nil
            )
            try await storage.save(saved, id: txId)
        }
    }

    private static func mempoolTransaction(_ txId: String, blockHeight: Int?) throws -> MempoolTransactionResponse {
        let status = blockHeight.map { #"{"confirmed": true, "block_height": \#($0)}"# } ?? #"{"confirmed": false}"#
        let json = """
        {"txid": "\(txId)", "version": 2, "locktime": 0, "size": 200, "weight": 800,
         "fee": 1000, "vout": [{"value": 50000}], "status": \(status)}
        """
        return try JSONDecoder().decode(MempoolTransactionResponse.self, from: Data(json.utf8))
    }

    private func transaction(_ sut: TransactionListViewModel, _ txId: String) -> WatchTransactionResponse? {
        sut.uiState.transactions.first { $0.txId == txId }
    }

    // MARK: - Tip height

    func test_loadTransactions_fetchesTipHeightOncePerRefresh() async throws {
        try await save([Self.txA, Self.txB, Self.txC])
        api.transactions = [
            Self.txA: .success(try Self.mempoolTransaction(Self.txA, blockHeight: 90)),
            Self.txB: .success(try Self.mempoolTransaction(Self.txB, blockHeight: 95)),
            Self.txC: .success(try Self.mempoolTransaction(Self.txC, blockHeight: nil)),
        ]
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertEqual(api.tipHeightCalls, 1)
        XCTAssertEqual(Set(api.transactionCalls), [Self.txA, Self.txB, Self.txC])
    }

    func test_loadTransactions_usesTheSameTipHeightForEveryConfirmationCount() async throws {
        try await save([Self.txA, Self.txB, Self.txC])
        api.tipHeightResult = .success(100)
        api.transactions = [
            Self.txA: .success(try Self.mempoolTransaction(Self.txA, blockHeight: 100)),
            Self.txB: .success(try Self.mempoolTransaction(Self.txB, blockHeight: 91)),
            Self.txC: .success(try Self.mempoolTransaction(Self.txC, blockHeight: nil)),
        ]
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertEqual(transaction(sut, Self.txA)?.confirmations, 1)
        XCTAssertEqual(transaction(sut, Self.txA)?.status, .confirmed)
        XCTAssertEqual(transaction(sut, Self.txB)?.confirmations, 10)
        XCTAssertEqual(transaction(sut, Self.txC)?.confirmations, 0)
        XCTAssertEqual(transaction(sut, Self.txC)?.status, .pending)
    }

    func test_loadTransactions_withoutTipHeight_keepsSavedConfirmedTransaction() async throws {
        try await save([Self.txA], status: .confirmed, confirmations: 3)
        try await save([Self.txC])
        api.tipHeightResult = .failure(HTTPError.serviceUnavailable)
        api.transactions = [
            Self.txA: .success(try Self.mempoolTransaction(Self.txA, blockHeight: 90)),
            Self.txC: .success(try Self.mempoolTransaction(Self.txC, blockHeight: nil)),
        ]
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertEqual(transaction(sut, Self.txA)?.confirmations, 3, "No tip height: the saved count is kept")
        XCTAssertEqual(transaction(sut, Self.txC)?.feeSats, 1000, "Pending transactions still refresh")
        XCTAssertTrue(sut.uiState.loadingTxIds.isEmpty)
    }

    // MARK: - Awaited refresh

    func test_loadTransactions_returnsOnlyAfterEveryRefreshFinished() async throws {
        try await save([Self.txA, Self.txB])
        api.delayNanoseconds = 200_000_000
        api.transactions = [
            Self.txA: .success(try Self.mempoolTransaction(Self.txA, blockHeight: 99)),
            Self.txB: .success(try Self.mempoolTransaction(Self.txB, blockHeight: nil)),
        ]
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertTrue(sut.uiState.loadingTxIds.isEmpty)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertEqual(transaction(sut, Self.txA)?.confirmations, 2)
        XCTAssertEqual(transaction(sut, Self.txB)?.feeSats, 1000)
    }

    func test_loadTransactions_persistsRefreshedTransactions() async throws {
        try await save([Self.txA])
        api.transactions = [Self.txA: .success(try Self.mempoolTransaction(Self.txA, blockHeight: 100))]
        let sut = makeSUT()

        await sut.loadTransactions()

        let persisted = try await storage.fetch(WatchTransactionResponse.self, id: Self.txA)
        XCTAssertEqual(persisted?.status, .confirmed)
        XCTAssertEqual(persisted?.confirmations, 1)
    }

    func test_loadTransactions_notFound_marksTransactionNotFound() async throws {
        try await save([Self.txA])
        api.transactions = [Self.txA: .failure(HTTPError.notFound)]
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertEqual(transaction(sut, Self.txA)?.status, .notFound)
    }

    func test_loadTransactions_withNothingSaved_doesNotCallTheAPI() async {
        let sut = makeSUT()

        await sut.loadTransactions()

        XCTAssertTrue(sut.uiState.transactions.isEmpty)
        XCTAssertEqual(api.tipHeightCalls, 0)
        XCTAssertTrue(api.transactionCalls.isEmpty)
    }

    // MARK: - Delete

    func test_deleteTransaction_hasRemovedItFromListAndStorageWhenItReturns() async throws {
        try await save([Self.txA, Self.txB])
        let sut = makeSUT()
        sut.uiState.transactions = try await storage.fetchAll(WatchTransactionResponse.self)

        await sut.deleteTransaction(txId: Self.txA)

        XCTAssertNil(transaction(sut, Self.txA))
        XCTAssertNotNil(transaction(sut, Self.txB), "Only the deleted transaction is removed")
        let deleted = try await storage.fetch(WatchTransactionResponse.self, id: Self.txA)
        let kept = try await storage.fetch(WatchTransactionResponse.self, id: Self.txB)
        XCTAssertNil(deleted)
        XCTAssertNotNil(kept)
    }

    func test_deleteTransaction_clearsItsRefreshIndicator() async throws {
        try await save([Self.txA])
        let sut = makeSUT()
        sut.uiState.transactions = try await storage.fetchAll(WatchTransactionResponse.self)
        sut.uiState.loadingTxIds = [Self.txA]

        await sut.deleteTransaction(txId: Self.txA)

        XCTAssertFalse(sut.uiState.isRefreshing(Self.txA))
    }

    func test_deleteTransaction_whenStorageFails_keepsTheTransaction() async throws {
        let failingStorage = InMemoryPersistentStorage()
        try await failingStorage.save(Self.pendingTransaction(Self.txA), id: Self.txA)
        failingStorage.deleteError = PersistentStorableError.encodingFailed
        let sut = TransactionListViewModel(storage: failingStorage, mempoolSpaceAPI: api)
        sut.uiState.transactions = [Self.pendingTransaction(Self.txA)]

        await sut.deleteTransaction(txId: Self.txA)

        XCTAssertNotNil(transaction(sut, Self.txA))
        let stored = try await failingStorage.fetch(WatchTransactionResponse.self, id: Self.txA)
        XCTAssertNotNil(stored)
    }

    // MARK: - Notification permission

    private struct RequestFailed: Error {}

    private func makeSUT(authorizer: StubNotificationAuthorizer) -> TransactionListViewModel {
        TransactionListViewModel(storage: storage, mempoolSpaceAPI: api, notificationAuthorizer: authorizer)
    }

    func test_checkNotificationPermission_notAskedYet_presentsThePermissionSheet() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined)
        let sut = makeSUT(authorizer: authorizer)

        let canRegister = await sut.checkNotificationPermission()

        XCTAssertFalse(canRegister)
        XCTAssertTrue(sut.uiState.isPresentingNotificationPermission)
        XCTAssertFalse(sut.uiState.isPresentingNotificationsDisabledAlert)
        XCTAssertEqual(authorizer.requestCount, 0, "The system prompt waits for the sheet's Allow button")
    }

    func test_checkNotificationPermission_turnedOff_presentsTheDisabledAlert() async {
        let sut = makeSUT(authorizer: StubNotificationAuthorizer(.denied))

        let canRegister = await sut.checkNotificationPermission()

        XCTAssertFalse(canRegister)
        XCTAssertTrue(sut.uiState.isPresentingNotificationsDisabledAlert)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
    }

    func test_checkNotificationPermission_allowed_registersRightAway() async {
        for status in [UNAuthorizationStatus.authorized, .provisional, .ephemeral] {
            let sut = makeSUT(authorizer: StubNotificationAuthorizer(status))

            let canRegister = await sut.checkNotificationPermission()

            XCTAssertTrue(canRegister, "\(status.rawValue)")
            XCTAssertFalse(sut.uiState.isPresentingNotificationPermission, "\(status.rawValue)")
            XCTAssertFalse(sut.uiState.isPresentingNotificationsDisabledAlert, "\(status.rawValue)")
        }
    }

    func test_allowNotifications_granted_registersForPushAndClosesTheSheet() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(true))
        let sut = makeSUT(authorizer: authorizer)
        _ = await sut.checkNotificationPermission()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 1)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
    }

    func test_allowNotifications_declined_doesNotRegisterAndClosesTheSheet() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(false))
        let sut = makeSUT(authorizer: authorizer)
        _ = await sut.checkNotificationPermission()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
    }

    func test_allowNotifications_failure_doesNotRegisterAndClosesTheSheet() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .failure(RequestFailed()))
        let sut = makeSUT(authorizer: authorizer)
        _ = await sut.checkNotificationPermission()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
    }

    func test_skipNotificationPermission_closesTheSheetWithoutAsking() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined)
        let sut = makeSUT(authorizer: authorizer)
        _ = await sut.checkNotificationPermission()

        sut.skipNotificationPermission()

        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
        XCTAssertEqual(authorizer.requestCount, 0)
        XCTAssertEqual(authorizer.registerCount, 0)
    }

    private static func pendingTransaction(_ txId: String) -> WatchTransactionResponse {
        WatchTransactionResponse(
            confirmations: 0, status: .pending, txId: txId, valueBtc: nil,
            feeSats: nil, estimatedMinutes: nil, senderAddress: nil, blockPosition: nil
        )
    }
}
