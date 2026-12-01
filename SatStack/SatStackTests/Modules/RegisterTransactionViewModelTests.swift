import SwiftData
import XCTest
@testable import SatStack

/// Covers how the "Watch Transaction" flow handles the APNs device token.
@MainActor
final class RegisterTransactionViewModelTests: XCTestCase {

    // MARK: - Constants

    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"

    private static let watchResponseJSON = Data("""
    {
        "confirmations": 0,
        "status": "pending",
        "txId": "\(txId)"
    }
    """.utf8)

    // MARK: - Dependencies

    private var network: MockNetworkManager!
    private var liveActivityManager: StubLiveActivityManager!
    private var tokenProvider: StubAPNsTokenProvider!
    private var container: ModelContainer!

    override func setUpWithError() throws {
        try super.setUpWithError()
        network = MockNetworkManager()
        network.stubbedResponseData = Self.watchResponseJSON
        liveActivityManager = StubLiveActivityManager()
        tokenProvider = StubAPNsTokenProvider(token: nil)
        container = try ModelContainer(
            for: PersistedItem.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() {
        network = nil
        liveActivityManager = nil
        tokenProvider = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT() -> RegisterTransactionViewModel {
        let sut = RegisterTransactionViewModel(
            tokenProvider: tokenProvider,
            tokenTimeout: .milliseconds(10),
            api: MempoolMonitorAPI(baseURL: URL(string: "https://api.example.com")!, apiKey: "", network: network),
            liveActivityManager: liveActivityManager,
            storage: SwiftDataStorable(modelContainer: container)
        )
        sut.uiState.txid = Self.txId
        return sut
    }

    private func capturedBody() throws -> [String: Any] {
        let request = try XCTUnwrap(network.capturedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    // MARK: - No device token

    func test_watchTransaction_withoutDeviceToken_doesNotCallBackend() async {
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 0, "A watch without a device token can never notify")
        XCTAssertTrue(liveActivityManager.startedTxIds.isEmpty)
    }

    func test_watchTransaction_withoutDeviceToken_showsNotificationsUnavailableError() async {
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertTrue(sut.uiState.isShowingError)
        XCTAssertEqual(sut.uiState.errorMessage, RegisterTransactionViewModel.notificationsUnavailableMessage)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.statusIsSuccess)
        XCTAssertFalse(sut.uiState.shouldDismiss)
    }

    func test_watchTransaction_withEmptyDeviceToken_doesNotCallBackend() async {
        tokenProvider.token = ""
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 0)
        XCTAssertTrue(sut.uiState.isShowingError)
    }

    func test_watchTransaction_waitsForTokenWithConfiguredTimeout() async {
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(tokenProvider.requestedTimeouts, [.milliseconds(10)])
    }

    // MARK: - Device token available

    func test_watchTransaction_withDeviceToken_sendsIt() async throws {
        tokenProvider.token = "device-token"
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 1)
        let body = try capturedBody()
        XCTAssertEqual(body["deviceToken"] as? String, "device-token")
        XCTAssertEqual(body["txId"] as? String, Self.txId)
        XCTAssertEqual(liveActivityManager.startedTxIds, [Self.txId])
        XCTAssertFalse(sut.uiState.isShowingError)
        XCTAssertTrue(sut.uiState.statusIsSuccess)
    }
}
