import SwiftData
import XCTest
@testable import SatStack

/// Covers how the "Watch Transaction" flow uses the APNs device token and the
/// Live Activity token when registering a watch.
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
        tokenProvider = StubAPNsTokenProvider(deviceToken: nil)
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

    // MARK: - Notifications not allowed

    func test_deniedNotifications_withActivityToken_registersWithoutDeviceToken_withoutWaiting() async throws {
        tokenProvider.allowsAlerts = false
        liveActivityManager.activityToken = "activity-token"
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertTrue(tokenProvider.requestedTimeouts.isEmpty, "No wait when alerts cannot reach the user")
        XCTAssertEqual(network.callCount, 1)
        let body = try capturedBody()
        XCTAssertNil(body["deviceToken"], "No device token is sent, not even an empty one")
        XCTAssertEqual(body["activityToken"] as? String, "activity-token")
        XCTAssertFalse(sut.uiState.isShowingError)
        XCTAssertTrue(sut.uiState.statusIsSuccess)
    }

    func test_deniedNotifications_withKnownDeviceToken_sendsItWithoutWaiting() async throws {
        tokenProvider.allowsAlerts = false
        tokenProvider.deviceToken = "known-token"
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertTrue(tokenProvider.requestedTimeouts.isEmpty)
        XCTAssertEqual(try capturedBody()["deviceToken"] as? String, "known-token")
    }

    // MARK: - Notifications allowed

    func test_authorizedNotifications_waitsForLateToken_andSendsIt() async throws {
        tokenProvider.allowsAlerts = true
        tokenProvider.tokenArrivingDuringWait = "late-token"
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(tokenProvider.requestedTimeouts, [.milliseconds(10)])
        XCTAssertEqual(network.callCount, 1)
        XCTAssertEqual(try capturedBody()["deviceToken"] as? String, "late-token")
        XCTAssertFalse(sut.uiState.isShowingError)
    }

    func test_withDeviceToken_sendsIt() async throws {
        tokenProvider.deviceToken = "device-token"
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 1)
        let body = try capturedBody()
        XCTAssertEqual(body["deviceToken"] as? String, "device-token")
        XCTAssertEqual(body["txId"] as? String, Self.txId)
        XCTAssertEqual(liveActivityManager.startedTxIds, [Self.txId])
        XCTAssertTrue(sut.uiState.statusIsSuccess)
    }

    // MARK: - Neither token

    func test_noDeviceTokenAndNoActivityToken_showsErrorAndDoesNotCallBackend() async {
        tokenProvider.allowsAlerts = true
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 0, "Nothing could ever tell the user about this watch")
        XCTAssertTrue(sut.uiState.isShowingError)
        XCTAssertEqual(sut.uiState.errorMessage, RegisterTransactionViewModel.cannotWatchMessage)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertFalse(sut.uiState.statusIsSuccess)
        XCTAssertFalse(sut.uiState.shouldDismiss)
    }

    func test_emptyDeviceTokenAndNoActivityToken_isTreatedAsNoToken() async {
        tokenProvider.deviceToken = ""
        let sut = makeSUT()

        await sut.watchTransaction()

        XCTAssertEqual(network.callCount, 0)
        XCTAssertTrue(sut.uiState.isShowingError)
    }
}
