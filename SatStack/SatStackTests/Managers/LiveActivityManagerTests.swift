import XCTest
@testable import SatStack

/// Covers push-token rotation handling. Starting real Live Activities needs
/// ActivityKit on a device, so these tests exercise `handlePushToken` directly.
final class LiveActivityManagerTests: XCTestCase {

    // MARK: - Constants

    private static let suiteName = "LiveActivityManagerTests"
    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"
    private static let tokenKey = "live_activity_registered_token_\(txId)"

    private static let watchResponseJSON = Data("""
    {
        "confirmations": 0,
        "status": "pending",
        "txId": "\(txId)"
    }
    """.utf8)

    // MARK: - Dependencies

    private var mockNetwork: MockNetworkManager!
    private var defaults: UserDefaults!
    private var storage: UserDefaultsStorable!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        mockNetwork = MockNetworkManager()
        mockNetwork.stubbedResponseData = Self.watchResponseJSON
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        storage = UserDefaultsStorable(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        storage = nil
        mockNetwork = nil
        super.tearDown()
    }

    // MARK: - Helpers

    @MainActor
    private func makeSUT(deviceToken: String? = "device-token") -> LiveActivityManager {
        let api = MempoolMonitorAPI(
            baseURL: URL(string: "https://api.example.com")!,
            apiKey: "",
            network: mockNetwork
        )
        return LiveActivityManager(api: api, storage: storage, deviceTokenProvider: { deviceToken })
    }

    private func capturedBody() throws -> [String: Any] {
        let request = try XCTUnwrap(mockNetwork.capturedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    // MARK: - Rotation

    @MainActor
    func test_handlePushToken_reRegistersWhenTokenChanges() async throws {
        storage.set("old-token", forKey: Self.tokenKey)
        let sut = makeSUT()

        await sut.handlePushToken("new-token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 1)
        let request = try XCTUnwrap(mockNetwork.capturedRequests.first)
        XCTAssertEqual(request.url?.path, "/tx/watch")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try capturedBody()
        XCTAssertEqual(body["txId"] as? String, Self.txId)
        XCTAssertEqual(body["activityToken"] as? String, "new-token")
        XCTAssertEqual(body["deviceToken"] as? String, "device-token")
    }

    @MainActor
    func test_handlePushToken_reRegistersWhenNoTokenWasRecorded() async throws {
        let sut = makeSUT()

        await sut.handlePushToken("token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 1)
    }

    @MainActor
    func test_handlePushToken_skipsWhenTokenIsAlreadyRegistered() async {
        storage.set("same-token", forKey: Self.tokenKey)
        let sut = makeSUT()

        await sut.handlePushToken("same-token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 0)
    }

    @MainActor
    func test_handlePushToken_skipsEmptyToken() async {
        let sut = makeSUT()

        await sut.handlePushToken("", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 0)
    }

    @MainActor
    func test_handlePushToken_withoutDeviceToken_reRegistersTheActivityTokenAlone() async throws {
        storage.set("old-token", forKey: Self.tokenKey)
        let sut = makeSUT(deviceToken: nil)

        await sut.handlePushToken("new-token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 1, "The Live Activity must keep updating after a rotation")
        let body = try capturedBody()
        XCTAssertEqual(body["activityToken"] as? String, "new-token")
        XCTAssertNil(body["deviceToken"], "No device token is sent, not even an empty one")
    }

    @MainActor
    func test_handlePushToken_withEmptyDeviceToken_omitsIt() async throws {
        let sut = makeSUT(deviceToken: "")

        await sut.handlePushToken("new-token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 1)
        XCTAssertNil(try capturedBody()["deviceToken"])
    }

    @MainActor
    func test_handlePushToken_keepsPreviousTokenWhenRequestFails() async {
        storage.set("old-token", forKey: Self.tokenKey)
        mockNetwork.stubbedError = HTTPError.invalidResponse
        let sut = makeSUT()

        await sut.handlePushToken("new-token", txId: Self.txId)

        XCTAssertEqual(mockNetwork.callCount, 1)
        XCTAssertEqual(storage.string(forKey: Self.tokenKey), "old-token")
    }
}
