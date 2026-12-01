import UserNotifications
import XCTest
@testable import SatStack

@MainActor
final class APNsTokenManagerTests: XCTestCase {

    // MARK: - Dependencies

    private static let suiteName = "APNsTokenManagerTests"
    private static let tokenKey = "apns_device_token"

    private var defaults: UserDefaults!
    private var storage: UserDefaultsStorable!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        storage = UserDefaultsStorable(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        storage = nil
        super.tearDown()
    }

    // MARK: - Registration failure

    func test_handleRegistrationFailure_keepsTheLastGoodToken() {
        let sut = APNsTokenManager(storage: storage)
        sut.saveToken("good-token")

        sut.handleRegistrationFailure(URLError(.notConnectedToInternet))

        XCTAssertEqual(sut.deviceToken, "good-token")
        XCTAssertEqual(storage.string(forKey: Self.tokenKey), "good-token")
        XCTAssertEqual(APNsTokenManager(storage: storage).deviceToken, "good-token", "The token must survive a relaunch")
    }

    // MARK: - Authorization

    func test_allowsAlerts_onlyForAuthorizationsThatShowAlerts() {
        XCTAssertTrue(APNsTokenManager.allowsAlerts(.authorized))
        XCTAssertTrue(APNsTokenManager.allowsAlerts(.provisional))
        XCTAssertTrue(APNsTokenManager.allowsAlerts(.ephemeral))
        XCTAssertFalse(APNsTokenManager.allowsAlerts(.denied))
        XCTAssertFalse(APNsTokenManager.allowsAlerts(.notDetermined))
    }

    // MARK: - deviceTokenForWatch

    func test_deviceTokenForWatch_denied_returnsAtOnceWithoutWaiting() async {
        let sut = APNsTokenManager(storage: storage, authorizationStatus: { .denied })
        let clock = ContinuousClock()
        let start = clock.now

        let token = await sut.deviceTokenForWatch(timeout: .seconds(30))

        XCTAssertNil(token)
        XCTAssertLessThan(clock.now - start, .seconds(5), "Must not wait for a token when alerts are denied")
    }

    func test_deviceTokenForWatch_notDetermined_returnsKnownTokenAtOnce() async {
        storage.set("stored-token", forKey: Self.tokenKey)
        let sut = APNsTokenManager(storage: storage, authorizationStatus: { .notDetermined })

        let token = await sut.deviceTokenForWatch(timeout: .seconds(30))

        XCTAssertEqual(token, "stored-token")
    }

    func test_deviceTokenForWatch_authorized_waitsForLateToken() async {
        let sut = APNsTokenManager(storage: storage, authorizationStatus: { .authorized })

        async let waited = sut.deviceTokenForWatch(timeout: .seconds(30))
        try? await Task.sleep(for: .milliseconds(100))
        sut.saveToken("late-token")

        let token = await waited
        XCTAssertEqual(token, "late-token")
    }

    // MARK: - waitForToken

    func test_waitForToken_returnsKnownTokenImmediately() async {
        storage.set("stored-token", forKey: Self.tokenKey)
        let sut = APNsTokenManager(storage: storage)

        let token = await sut.waitForToken(timeout: .seconds(30))

        XCTAssertEqual(token, "stored-token")
    }

    func test_waitForToken_returnsNil_whenNoTokenArrivesInTime() async {
        let sut = APNsTokenManager(storage: storage)

        let token = await sut.waitForToken(timeout: .milliseconds(50))

        XCTAssertNil(token)
    }

    func test_waitForToken_returnsTokenSavedWhileWaiting() async {
        let sut = APNsTokenManager(storage: storage)
        let clock = ContinuousClock()
        let start = clock.now

        async let waited = sut.waitForToken(timeout: .seconds(30))
        // Lets the waiter suspend before the token arrives.
        try? await Task.sleep(for: .milliseconds(100))
        sut.saveToken("late-token")
        let token = await waited

        XCTAssertEqual(token, "late-token")
        XCTAssertLessThan(clock.now - start, .seconds(5), "The waiter must be resumed by the token, not the timeout")
    }

    func test_waitForToken_resumesEveryWaiter() async {
        let sut = APNsTokenManager(storage: storage)

        async let first = sut.waitForToken(timeout: .seconds(30))
        async let second = sut.waitForToken(timeout: .seconds(30))
        try? await Task.sleep(for: .milliseconds(100))
        sut.saveToken("shared-token")
        let tokens = await [first, second]

        XCTAssertEqual(tokens, ["shared-token", "shared-token"])
    }
}
