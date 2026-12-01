import XCTest
@testable import SatStack

/// Covers the device-owner authentication that guards destructive and
/// seed-revealing wallet actions.
@MainActor
final class WalletsViewModelTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var authenticator: StubDeviceOwnerAuthenticator!
    private var syncManager: StubWalletSyncManager!
    private var secrets: InMemorySecretStorage!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        authenticator = StubDeviceOwnerAuthenticator(result: .authenticated)
        syncManager = StubWalletSyncManager()
        secrets = InMemorySecretStorage()
    }

    override func tearDown() {
        storage = nil
        authenticator = nil
        syncManager = nil
        secrets = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private let wallet = Wallet(
        id: UUID(),
        name: "Savings",
        theme: .bitcoin,
        balanceBTC: 0.5,
        mnemonicPhrase: "abandon ability able about above absent absorb abstract absurd abuse access accident"
    )

    /// Builds the view model, lets its initial (empty) load finish, then injects `wallet`.
    private func makeSUT() async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: syncManager,
            walletLifecycleService: MockWalletService(),
            swiftDataStorage: storage,
            keychainStorage: secrets,
            authenticator: authenticator,
            userDefaults: try makeIsolatedDefaults()
        )
        // `init` loads wallets and the total balance in two tasks; wait for both so
        // they cannot overwrite the state set below.
        for _ in 0..<200 where storage.fetchAllCallCount < 2 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        sut.uiState.wallets = [wallet]
        sut.uiState.selectedWalletId = wallet.id
        return sut
    }

    // MARK: - deleteWallet

    func test_deleteWallet_authenticated_removesWallet() async throws {
        let sut = try await makeSUT()

        let deleted = await sut.deleteWallet(id: wallet.id, seedBackupConfirmed: true)

        XCTAssertTrue(deleted)
        XCTAssertEqual(authenticator.reasons.count, 1)
        XCTAssertTrue(sut.uiState.wallets.isEmpty)
    }

    func test_deleteWallet_denied_keepsWallet() async throws {
        let sut = try await makeSUT()
        authenticator.result = .denied

        let deleted = await sut.deleteWallet(id: wallet.id, seedBackupConfirmed: true)

        XCTAssertFalse(deleted)
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [wallet.id])
        XCTAssertNil(sut.uiState.authenticationErrorMessage)
    }

    func test_deleteWallet_unavailable_keepsWalletAndExplains() async throws {
        let sut = try await makeSUT()
        authenticator.result = .unavailable

        let deleted = await sut.deleteWallet(id: wallet.id, seedBackupConfirmed: true)

        XCTAssertFalse(deleted)
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [wallet.id])
        XCTAssertTrue(sut.uiState.isPresentingAuthenticationError)
    }

    // MARK: - Seed backup confirmation

    func test_requiresSeedBackupConfirmation_seedWalletWithBalance() async throws {
        let sut = try await makeSUT()
        sut.uiState.walletSyncStates[wallet.id] = .synced
        sut.uiState.walletBalances[wallet.id] = 1

        XCTAssertTrue(sut.requiresSeedBackupConfirmation(toDelete: wallet.id))
    }

    func test_requiresSeedBackupConfirmation_emptySyncedSeedWallet_isNotRequired() async throws {
        let sut = try await makeSUT()
        sut.uiState.walletSyncStates[wallet.id] = .synced
        sut.uiState.walletBalances[wallet.id] = 0

        XCTAssertFalse(sut.requiresSeedBackupConfirmation(toDelete: wallet.id))
    }

    func test_requiresSeedBackupConfirmation_unsyncedSeedWallet_isRequired() async throws {
        let sut = try await makeSUT()
        sut.uiState.walletBalances[wallet.id] = 0
        sut.uiState.walletSyncStates[wallet.id] = .failed("offline")

        XCTAssertTrue(sut.requiresSeedBackupConfirmation(toDelete: wallet.id))
    }

    func test_requiresSeedBackupConfirmation_watchOnlyWallet_isNotRequired() async throws {
        let sut = try await makeSUT()
        let watchOnly = Wallet(id: UUID(), name: "Watch", theme: .watchOnly, balanceBTC: 2, descriptor: "tb1qexample")
        sut.uiState.wallets.append(watchOnly)

        XCTAssertFalse(sut.requiresSeedBackupConfirmation(toDelete: watchOnly.id))
    }

    func test_deleteWallet_fundedSeedWalletWithoutBackupConfirmation_isRefused() async throws {
        let sut = try await makeSUT()

        let deleted = await sut.deleteWallet(id: wallet.id, seedBackupConfirmed: false)

        XCTAssertFalse(deleted)
        XCTAssertTrue(authenticator.reasons.isEmpty)
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [wallet.id])
    }

    func test_deleteWallet_watchOnlyWallet_needsOnlyAuthentication() async throws {
        let sut = try await makeSUT()
        let watchOnly = Wallet(id: UUID(), name: "Watch", theme: .watchOnly, balanceBTC: 2, descriptor: "tb1qexample")
        sut.uiState.wallets.append(watchOnly)

        let deleted = await sut.deleteWallet(id: watchOnly.id, seedBackupConfirmed: false)

        XCTAssertTrue(deleted)
        XCTAssertEqual(authenticator.reasons.count, 1)
        XCTAssertFalse(sut.uiState.wallets.contains { $0.id == watchOnly.id })
    }

    // MARK: - Seed backup

    func test_revealSeedBackup_loadsThePhraseOnlyAfterAuthentication() async throws {
        let sut = try await makeSUT()
        secrets.values[WalletsViewModel.mnemonicKey(for: wallet.id)] = wallet.mnemonicPhrase

        authenticator.result = .denied
        let deniedReveal = await sut.revealSeedBackup(for: wallet.id)
        XCTAssertFalse(deniedReveal)
        XCTAssertNil(sut.uiState.seedBackupWords)

        authenticator.result = .authenticated
        let revealed = await sut.revealSeedBackup(for: wallet.id)
        XCTAssertTrue(revealed)
        XCTAssertEqual(sut.uiState.seedBackupWords?.joined(separator: " "), wallet.mnemonicPhrase)
        XCTAssertEqual(authenticator.reasons.count, 2)

        sut.hideSeedBackup()
        XCTAssertNil(sut.uiState.seedBackupWords)
    }

    func test_revealSeedBackup_phraseNotReadable_explains() async throws {
        let sut = try await makeSUT()
        secrets.readError = KeychainError.interactionNotAllowed

        let revealed = await sut.revealSeedBackup(for: wallet.id)

        XCTAssertFalse(revealed)
        XCTAssertNil(sut.uiState.seedBackupWords)
        XCTAssertTrue(sut.uiState.isPresentingSeedBackupError)
    }

    // MARK: - Wallet data deletion

    func test_deleteWallet_deletesTheWalletsLocalData() async throws {
        let service = SpyWalletService()
        let sut = WalletsViewModel(
            syncManager: syncManager,
            walletLifecycleService: service,
            swiftDataStorage: storage,
            keychainStorage: secrets,
            authenticator: authenticator,
            userDefaults: try makeIsolatedDefaults()
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        sut.uiState.wallets = [wallet]
        secrets.values[WalletsViewModel.mnemonicKey(for: wallet.id)] = wallet.mnemonicPhrase

        await sut.deleteWallet(id: wallet.id, seedBackupConfirmed: true)
        for _ in 0..<200 where service.deletedWalletDataIds.isEmpty {
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(service.deletedWalletDataIds, [wallet.id])
        XCTAssertNil(secrets.values[WalletsViewModel.mnemonicKey(for: wallet.id)])
    }

    // MARK: - Balance events

    /// Publishes a sync event and lets the view model handle it on the main actor.
    private func publish(_ event: WalletSyncEvent) async throws {
        syncManager.send(event)
        try await Task.sleep(nanoseconds: 50_000_000)
    }

    func test_balanceUpdated_storesTotalAndPendingPart() async throws {
        let sut = try await makeSUT()

        try await publish(.balanceUpdated(walletId: wallet.id, balance: WalletBalance(spendableSats: 60_000, pendingSats: 40_000)))

        XCTAssertEqual(sut.uiState.walletBalances[wallet.id], 100_000)
        XCTAssertEqual(sut.uiState.wallets.first?.balanceSats, 100_000)
        XCTAssertEqual(sut.uiState.wallets.first?.pendingSats, 40_000)
        XCTAssertEqual(sut.uiState.wallets.first?.spendableSats, 60_000)
        let stored = try await storage.fetch(Wallet.self, id: wallet.id.uuidString)
        XCTAssertEqual(stored?.pendingSats, 40_000)
    }

    func test_requiresSeedBackupConfirmation_onlyPendingFunds_isRequired() async throws {
        let sut = try await makeSUT()
        try await publish(.syncStateChanged(walletId: wallet.id, state: .synced))

        try await publish(.balanceUpdated(walletId: wallet.id, balance: WalletBalance(spendableSats: 0, pendingSats: 5_000)))

        XCTAssertTrue(sut.requiresSeedBackupConfirmation(toDelete: wallet.id))
    }

    func test_walletRecordSavedBeforePendingExisted_decodesWithoutIt() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"Savings","theme":"bitcoin","balanceBTC":0.5}"#

        let decoded = try JSONDecoder().decode(Wallet.self, from: Data(json.utf8))

        XCTAssertNil(decoded.pendingSats)
        XCTAssertEqual(decoded.spendableSats, 50_000_000)
    }
}
