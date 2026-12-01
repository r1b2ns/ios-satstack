import UserNotifications
import XCTest
@testable import SatStack

/// Covers the notification permission asked for before a wallet is added: the add
/// button, and the Allow and Skip buttons of the permission sheet.
@MainActor
final class WalletsViewModelNotificationPermissionTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
    }

    override func tearDown() {
        storage = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private struct RequestFailed: Error {}

    /// Builds the view model and waits until its initial (empty) load has finished.
    private func makeSUT(authorizer: StubNotificationAuthorizer) async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: MockWalletService(),
            swiftDataStorage: storage,
            keychainStorage: InMemorySecretStorage(),
            authenticator: StubDeviceOwnerAuthenticator(),
            userDefaults: try makeIsolatedDefaults(),
            notificationAuthorizer: authorizer
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 || sut.uiState.isLoadingWallets {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        return sut
    }

    // MARK: - Add button

    func test_requestAddWallet_notAskedYet_presentsThePermissionSheetFirst() async throws {
        let authorizer = StubNotificationAuthorizer(.notDetermined)
        let sut = try await makeSUT(authorizer: authorizer)

        await sut.requestAddWallet()

        XCTAssertTrue(sut.uiState.isPresentingNotificationPermission)
        XCTAssertFalse(sut.uiState.isPresentingAddSheet)
        XCTAssertEqual(authorizer.requestCount, 0, "The system prompt waits for the sheet's Allow button")
    }

    func test_requestAddWallet_alreadyAnswered_presentsTheAddSheet() async throws {
        for status in [UNAuthorizationStatus.authorized, .denied, .provisional, .ephemeral] {
            storage = InMemoryPersistentStorage()
            let sut = try await makeSUT(authorizer: StubNotificationAuthorizer(status))
            sut.uiState.importScriptType = .legacy

            await sut.requestAddWallet()

            XCTAssertTrue(sut.uiState.isPresentingAddSheet, "\(status.rawValue)")
            XCTAssertFalse(sut.uiState.isPresentingNotificationPermission, "\(status.rawValue)")
            XCTAssertEqual(sut.uiState.importScriptType, .importDefault, "\(status.rawValue)")
        }
    }

    // MARK: - Permission sheet

    func test_allowNotifications_granted_registersForPushThenPresentsTheAddSheet() async throws {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(true))
        let sut = try await makeSUT(authorizer: authorizer)
        await sut.requestAddWallet()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 1)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
        XCTAssertTrue(sut.uiState.isPresentingAddSheet)
    }

    func test_allowNotifications_declined_doesNotRegisterAndPresentsTheAddSheet() async throws {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(false))
        let sut = try await makeSUT(authorizer: authorizer)
        await sut.requestAddWallet()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
        XCTAssertTrue(sut.uiState.isPresentingAddSheet)
    }

    func test_allowNotifications_failure_doesNotRegisterAndPresentsTheAddSheet() async throws {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .failure(RequestFailed()))
        let sut = try await makeSUT(authorizer: authorizer)
        await sut.requestAddWallet()

        await sut.allowNotifications()

        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
        XCTAssertTrue(sut.uiState.isPresentingAddSheet)
    }

    func test_skipNotificationPermission_presentsTheAddSheetWithoutAsking() async throws {
        let authorizer = StubNotificationAuthorizer(.notDetermined)
        let sut = try await makeSUT(authorizer: authorizer)
        await sut.requestAddWallet()

        sut.skipNotificationPermission()

        XCTAssertFalse(sut.uiState.isPresentingNotificationPermission)
        XCTAssertTrue(sut.uiState.isPresentingAddSheet)
        XCTAssertEqual(authorizer.requestCount, 0)
        XCTAssertEqual(authorizer.registerCount, 0)
    }
}
