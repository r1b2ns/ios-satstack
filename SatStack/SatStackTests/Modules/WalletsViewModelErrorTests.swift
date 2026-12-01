import XCTest
@testable import SatStack

/// Covers failures that must reach the user instead of only the log: deriving a
/// receive address and generating a new wallet.
@MainActor
final class WalletsViewModelErrorTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var service: SpyWalletService!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        service = SpyWalletService()
    }

    override func tearDown() {
        storage = nil
        service = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private let wallet = Wallet(
        id: UUID(),
        name: "Savings",
        theme: .bitcoin,
        balanceBTC: 0,
        mnemonicPhrase: "abandon ability able about above absent absorb abstract absurd abuse access accident"
    )

    /// Builds the view model, lets its initial (empty) load finish, then selects `wallet`.
    private func makeSUT() async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: service,
            swiftDataStorage: storage,
            keychainStorage: InMemorySecretStorage(),
            authenticator: StubDeviceOwnerAuthenticator(),
            userDefaults: try makeIsolatedDefaults()
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 || sut.uiState.isLoadingWallets {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        sut.uiState.wallets = [wallet]
        sut.uiState.selectedWalletId = wallet.id
        return sut
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Receive address

    func test_showReceiveAddress_failure_showsErrorInsteadOfLoading() async throws {
        let sut = try await makeSUT()
        service.receiveAddressResult = .failure(WalletServiceError.walletDatabaseUnavailable("busy"))

        sut.showReceiveAddress()
        try await waitUntil { sut.uiState.receiveAddressErrorMessage != nil }

        XCTAssertTrue(sut.uiState.isPresentingReceiveSheet)
        XCTAssertNil(sut.uiState.receiveAddress)
        XCTAssertEqual(
            sut.uiState.receiveAddressErrorMessage,
            WalletServiceError.walletDatabaseUnavailable("busy").localizedDescription
        )
    }

    func test_showReceiveAddress_retryAfterFailure_showsAddress() async throws {
        let sut = try await makeSUT()
        service.receiveAddressResult = .failure(WalletServiceError.walletDatabaseUnavailable("busy"))
        sut.showReceiveAddress()
        try await waitUntil { sut.uiState.receiveAddressErrorMessage != nil }

        service.receiveAddressResult = .success("tb1qretry")
        sut.showReceiveAddress()
        XCTAssertNil(sut.uiState.receiveAddressErrorMessage)
        try await waitUntil { sut.uiState.receiveAddress != nil }

        XCTAssertEqual(sut.uiState.receiveAddress, "tb1qretry")
        XCTAssertNil(sut.uiState.receiveAddressErrorMessage)
    }

    // MARK: - Wallet creation

    func test_createWallet_failure_returnsNilAndExplains() async throws {
        let sut = try await makeSUT()
        service.createResult = .failure(WalletServiceError.unknown("no entropy"))

        let result = await sut.createWallet()

        XCTAssertNil(result)
        XCTAssertTrue(sut.uiState.isPresentingWalletCreationError)
    }

    func test_createWallet_success_namesWallet() async throws {
        let sut = try await makeSUT()
        let created = Wallet(id: UUID(), name: "New Wallet", theme: .bitcoin, balanceBTC: 0, mnemonicPhrase: wallet.mnemonicPhrase)
        service.createResult = .success(WalletCreationResult(
            wallet: created,
            backup: WalletBackup(walletId: created.id, kind: .seedPhrase(["abandon"]))
        ))

        let result = await sut.createWallet()

        XCTAssertEqual(result?.wallet.id, created.id)
        XCTAssertEqual(result?.wallet.name, String(localized: "My Wallet \(2)"))
        XCTAssertFalse(sut.uiState.isPresentingWalletCreationError)
    }
}
