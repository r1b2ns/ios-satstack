import Security
import XCTest
@testable import SatStack

/// Covers how wallet secrets reach the Keychain and come back: a new wallet is only
/// added once its secret is stored and verified, and a stored wallet whose secret
/// can't be read is kept and explained instead of silently breaking.
@MainActor
final class WalletsViewModelKeyStorageTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var secrets: InMemorySecretStorage!
    private var service: SpyWalletService!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        secrets = InMemorySecretStorage()
        service = SpyWalletService()
    }

    override func tearDown() {
        storage = nil
        secrets = nil
        service = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private let seedWallet = Wallet(
        id: UUID(),
        name: "Savings",
        theme: .bitcoin,
        balanceBTC: 0,
        mnemonicPhrase: "abandon ability able about above absent absorb abstract absurd abuse access accident"
    )

    /// Builds the view model and waits until its initial load has finished.
    private func makeSUT() async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: service,
            swiftDataStorage: storage,
            keychainStorage: secrets,
            authenticator: StubDeviceOwnerAuthenticator()
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 || sut.uiState.isLoadingWallets {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        return sut
    }

    private func storedRecords() async throws -> [Wallet] {
        try await storage.fetchAll(Wallet.self)
    }

    // MARK: - Adding a wallet

    func test_addWallet_storesSecretAndRecord() async throws {
        let sut = try await makeSUT()
        sut.uiState.isPresentingAddSheet = true

        await sut.addWallet(seedWallet)

        XCTAssertEqual(secrets.values[WalletsViewModel.mnemonicKey(for: seedWallet.id)], seedWallet.mnemonicPhrase)
        let records = try await storedRecords()
        XCTAssertEqual(records.map(\.id), [seedWallet.id])
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [seedWallet.id])
        XCTAssertFalse(sut.uiState.isPresentingAddSheet)
        XCTAssertNil(sut.uiState.addWalletErrorMessage)
    }

    func test_addWallet_keychainWriteFails_addsNothingAndExplains() async throws {
        let sut = try await makeSUT()
        sut.uiState.isPresentingAddSheet = true
        secrets.writeError = KeychainError.unexpectedStatus(errSecIO)

        await sut.addWallet(seedWallet)

        XCTAssertTrue(sut.uiState.wallets.isEmpty)
        let records = try await storedRecords()
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(sut.uiState.isPresentingAddWalletError)
        XCTAssertTrue(sut.uiState.isPresentingAddSheet)
    }

    func test_addWallet_secretReadBackDiffers_rollsBack() async throws {
        let sut = try await makeSUT()
        secrets.readOverride = "something else"

        await sut.addWallet(seedWallet)

        XCTAssertTrue(sut.uiState.wallets.isEmpty)
        XCTAssertTrue(secrets.values.isEmpty)
        let records = try await storedRecords()
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(sut.uiState.isPresentingAddWalletError)
    }

    func test_addWallet_recordSaveFails_removesStoredSecret() async throws {
        let sut = try await makeSUT()
        storage.saveError = PersistentStorableError.encodingFailed

        await sut.addWallet(seedWallet)

        XCTAssertTrue(sut.uiState.wallets.isEmpty)
        XCTAssertTrue(secrets.values.isEmpty)
        XCTAssertTrue(sut.uiState.isPresentingAddWalletError)
    }

    func test_addWallet_withoutSecret_isRefused() async throws {
        let sut = try await makeSUT()
        let keyless = Wallet(id: UUID(), name: "Keyless", theme: .bitcoin, balanceBTC: 0)

        await sut.addWallet(keyless)

        XCTAssertTrue(sut.uiState.wallets.isEmpty)
        let records = try await storedRecords()
        XCTAssertTrue(records.isEmpty)
        XCTAssertTrue(sut.uiState.isPresentingAddWalletError)
    }

    func test_addWallet_confirmedTwice_listsWalletOnceAndKeepsSecret() async throws {
        let sut = try await makeSUT()

        async let first: Void = sut.addWallet(seedWallet)
        async let second: Void = sut.addWallet(seedWallet)
        _ = await (first, second)
        await sut.addWallet(seedWallet)

        XCTAssertEqual(sut.uiState.wallets.map(\.id), [seedWallet.id])
        XCTAssertEqual(secrets.values[WalletsViewModel.mnemonicKey(for: seedWallet.id)], seedWallet.mnemonicPhrase)
    }

    func test_importWallet_keychainWriteFails_throwsAndAddsNothing() async throws {
        let sut = try await makeSUT()
        let watchOnly = Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: "tb1qexample")
        service.importResult = .success(watchOnly)
        secrets.writeError = KeychainError.interactionNotAllowed

        do {
            try await sut.importWallet(input: "tb1qexample")
            XCTFail("Expected the import to fail")
        } catch {
            XCTAssertTrue(error is WalletPersistenceError)
        }

        XCTAssertTrue(sut.uiState.wallets.isEmpty)
        let records = try await storedRecords()
        XCTAssertTrue(records.isEmpty)
    }

    // MARK: - Loading stored wallets

    func test_loadWallets_recordWithoutSecret_isKeptAndMarkedMissing() async throws {
        try await storage.save(seedWallet, id: seedWallet.id.uuidString)

        let sut = try await makeSUT()

        XCTAssertEqual(sut.uiState.wallets.map(\.id), [seedWallet.id])
        XCTAssertEqual(sut.uiState.walletKeyIssues[seedWallet.id], .missing)
        XCTAssertEqual(sut.uiState.walletSyncStates[seedWallet.id], .failed(WalletKeyIssue.missing.message))
        let records = try await storedRecords()
        XCTAssertEqual(records.map(\.id), [seedWallet.id])
    }

    func test_loadWallets_keychainLocked_isUnavailableNotMissing() async throws {
        try await storage.save(seedWallet, id: seedWallet.id.uuidString)
        secrets.values[WalletsViewModel.mnemonicKey(for: seedWallet.id)] = seedWallet.mnemonicPhrase
        secrets.readError = KeychainError.interactionNotAllowed

        let sut = try await makeSUT()

        XCTAssertEqual(sut.uiState.walletKeyIssues[seedWallet.id], .unavailable)
        XCTAssertNil(sut.uiState.wallets.first?.mnemonicPhrase)
    }

    func test_reloadUnavailableWalletKeys_afterUnlock_loadsSecret() async throws {
        try await storage.save(seedWallet, id: seedWallet.id.uuidString)
        secrets.values[WalletsViewModel.mnemonicKey(for: seedWallet.id)] = seedWallet.mnemonicPhrase
        secrets.readError = KeychainError.interactionNotAllowed
        let sut = try await makeSUT()

        secrets.readError = nil
        await sut.reloadUnavailableWalletKeys()

        XCTAssertNil(sut.uiState.walletKeyIssues[seedWallet.id])
        XCTAssertEqual(sut.uiState.wallets.first?.mnemonicPhrase, seedWallet.mnemonicPhrase)
        XCTAssertNotEqual(sut.uiState.walletSyncStates[seedWallet.id], .failed(WalletKeyIssue.unavailable.message))
    }

    func test_walletWithoutKeys_cannotReceiveOrSend() async throws {
        try await storage.save(seedWallet, id: seedWallet.id.uuidString)
        let sut = try await makeSUT()
        sut.uiState.selectedWalletId = seedWallet.id

        sut.showReceiveAddress()
        sut.showSendSheet()

        XCTAssertFalse(sut.uiState.isPresentingReceiveSheet)
        XCTAssertFalse(sut.uiState.isPresentingSendSheet)
    }

    // MARK: - KeychainError

    func test_keychainError_lockedStatus_mapsToInteractionNotAllowed() {
        XCTAssertEqual(KeychainError(status: errSecInteractionNotAllowed), .interactionNotAllowed)
        XCTAssertEqual(KeychainError(status: errSecIO), .unexpectedStatus(errSecIO))
    }
}
