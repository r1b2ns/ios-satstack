import XCTest
@testable import SatStack

/// Covers how the import screen's input becomes a `WalletImportSource`.
@MainActor
final class WalletsViewModelImportTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var service: SpyWalletService!
    private var secrets: InMemorySecretStorage!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        service = SpyWalletService()
        secrets = InMemorySecretStorage()
    }

    override func tearDown() {
        storage = nil
        service = nil
        secrets = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Builds the view model and waits until its initial (empty) load has finished.
    private func makeSUT() async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: service,
            swiftDataStorage: storage,
            keychainStorage: secrets,
            authenticator: StubDeviceOwnerAuthenticator(),
            userDefaults: try makeIsolatedDefaults()
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 || sut.uiState.isLoadingWallets {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        return sut
    }

    private func watchOnlyWallet(_ key: String, scriptType: XpubScriptType?) -> Wallet {
        Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: key, xpubScriptType: scriptType)
    }

    /// The script type of the only `.xpub` source handed to the service, if any.
    private var importedScriptType: XpubScriptType? {
        guard service.importSources.count == 1, case .xpub(_, let scriptType) = service.importSources[0] else {
            return nil
        }
        return scriptType
    }

    // MARK: - Script type

    func test_importPlainXpub_usesChosenScriptType() async throws {
        let sut = try await makeSUT()
        sut.uiState.importScriptType = .taproot
        service.importResult = .success(watchOnlyWallet("xpubKey", scriptType: .taproot))

        try await sut.importWallet(input: "  xpubKey\n")

        XCTAssertEqual(importedScriptType, .taproot)
        XCTAssertEqual(sut.uiState.wallets.first?.xpubScriptType, .taproot)
    }

    func test_importZpub_usesScriptTypeOfItsPrefix() async throws {
        let sut = try await makeSUT()
        sut.uiState.importScriptType = .legacy
        service.importResult = .success(watchOnlyWallet("zpubKey", scriptType: .nativeSegwit))

        try await sut.importWallet(input: "zpubKey")

        XCTAssertEqual(importedScriptType, .nativeSegwit)
    }

    func test_importXpubAlreadyTrackedWithSameScript_isRejected() async throws {
        let sut = try await makeSUT()
        // Imported before the choice existed, so it is tracked as legacy.
        sut.uiState.wallets = [watchOnlyWallet("xpubKey", scriptType: nil)]
        sut.uiState.importScriptType = .legacy

        do {
            try await sut.importWallet(input: "xpubKey")
            XCTFail("Expected a duplicate error")
        } catch {
            XCTAssertTrue(service.importSources.isEmpty)
        }
    }

    func test_importXpubAlreadyTrackedWithOtherScript_isAllowed() async throws {
        let sut = try await makeSUT()
        sut.uiState.wallets = [watchOnlyWallet("xpubKey", scriptType: nil)]
        sut.uiState.importScriptType = .nativeSegwit
        service.importResult = .success(watchOnlyWallet("xpubKey", scriptType: .nativeSegwit))

        try await sut.importWallet(input: "xpubKey")

        XCTAssertEqual(importedScriptType, .nativeSegwit)
        XCTAssertEqual(sut.uiState.wallets.count, 2)
    }

    func test_showAddWallet_resetsScriptTypeToDefault() async throws {
        let sut = try await makeSUT()
        sut.uiState.importScriptType = .legacy

        sut.showAddWallet()

        XCTAssertEqual(sut.uiState.importScriptType, .importDefault)
    }

    // MARK: - Seed phrases

    private let phrase = "abandon ability able about above absent absorb abstract absurd abuse access accident"

    func test_importSeedPhrase_passesNormalizedWords() async throws {
        let sut = try await makeSUT()
        service.importResult = .success(
            Wallet(id: UUID(), name: "Imported Wallet", theme: .bitcoin, balanceBTC: 0, mnemonicPhrase: phrase)
        )

        try await sut.importWallet(input: "  ABANDON Ability\n\nable  about above absent absorb abstract absurd abuse access accident ")

        guard service.importSources.count == 1, case .seedPhrase(let words) = service.importSources[0] else {
            return XCTFail("Expected a seed phrase import")
        }
        XCTAssertEqual(words.joined(separator: " "), phrase)
    }

    func test_importSeedPhrase_alreadyImportedInOtherCase_isRejected() async throws {
        let sut = try await makeSUT()
        let savings = Wallet(id: UUID(), name: "Savings", theme: .bitcoin, balanceBTC: 0, mnemonicPhrase: phrase)
        sut.uiState.wallets = [savings]
        secrets.values[WalletsViewModel.mnemonicKey(for: savings.id)] = phrase

        do {
            try await sut.importWallet(input: phrase.uppercased())
            XCTFail("Expected a duplicate error")
        } catch {
            XCTAssertTrue(service.importSources.isEmpty)
        }
    }
}
