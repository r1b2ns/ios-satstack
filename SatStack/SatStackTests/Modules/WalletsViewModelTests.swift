import XCTest
@testable import SatStack

/// Covers the device-owner authentication that guards destructive and
/// seed-revealing wallet actions.
@MainActor
final class WalletsViewModelTests: XCTestCase {

    // MARK: - Constants

    private static let suiteName = "WalletsViewModelTests"

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var defaults: UserDefaults!
    private var authenticator: StubDeviceOwnerAuthenticator!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        authenticator = StubDeviceOwnerAuthenticator(result: .authenticated)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        storage = nil
        authenticator = nil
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
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: MockWalletService(),
            swiftDataStorage: storage,
            keychainStorage: UserDefaultsStorable(defaults: defaults),
            authenticator: authenticator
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

        let deleted = await sut.deleteWallet(id: wallet.id)

        XCTAssertTrue(deleted)
        XCTAssertEqual(authenticator.reasons.count, 1)
        XCTAssertTrue(sut.uiState.wallets.isEmpty)
    }

    func test_deleteWallet_denied_keepsWallet() async throws {
        let sut = try await makeSUT()
        authenticator.result = .denied

        let deleted = await sut.deleteWallet(id: wallet.id)

        XCTAssertFalse(deleted)
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [wallet.id])
        XCTAssertNil(sut.uiState.authenticationErrorMessage)
    }

    func test_deleteWallet_unavailable_keepsWalletAndExplains() async throws {
        let sut = try await makeSUT()
        authenticator.result = .unavailable

        let deleted = await sut.deleteWallet(id: wallet.id)

        XCTAssertFalse(deleted)
        XCTAssertEqual(sut.uiState.wallets.map(\.id), [wallet.id])
        XCTAssertTrue(sut.uiState.isPresentingAuthenticationError)
    }

    // MARK: - authorizeSeedBackup

    func test_authorizeSeedBackup_followsAuthenticationResult() async throws {
        let sut = try await makeSUT()

        let authorized = await sut.authorizeSeedBackup()
        XCTAssertTrue(authorized)

        authenticator.result = .denied
        let deniedAuthorization = await sut.authorizeSeedBackup()
        XCTAssertFalse(deniedAuthorization)

        XCTAssertEqual(authenticator.reasons.count, 2)
    }
}
