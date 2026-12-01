import UserNotifications
import XCTest
@testable import SatStack

/// Covers the view models of the About and Notifications screens of Settings.
@MainActor
final class SettingsScreensViewModelTests: XCTestCase {

    // MARK: - Notifications

    func test_notifications_startsAsChecking() {
        let sut = NotificationsViewModel(authorizer: StubNotificationAuthorizer(.authorized))

        XCTAssertEqual(sut.uiState.status, .checking)
        XCTAssertFalse(sut.uiState.isRequestingPermission)
    }

    func test_notifications_refresh_showsTheCurrentAuthorization() async {
        let cases: [(UNAuthorizationStatus, NotificationPermissionStatus)] = [
            (.authorized, .allowed),
            (.ephemeral, .allowed),
            (.provisional, .deliveredQuietly),
            (.denied, .denied),
            (.notDetermined, .notDetermined)
        ]

        for (authorization, expected) in cases {
            let sut = NotificationsViewModel(authorizer: StubNotificationAuthorizer(authorization))

            await sut.refresh()

            XCTAssertEqual(sut.uiState.status, expected, "\(authorization.rawValue)")
        }
    }

    func test_notifications_refresh_followsAChangeMadeInSettings() async {
        let authorizer = StubNotificationAuthorizer(.denied)
        let sut = NotificationsViewModel(authorizer: authorizer)
        await sut.refresh()

        authorizer.status = .authorized
        await sut.refresh()

        XCTAssertEqual(sut.uiState.status, .allowed)
    }

    // MARK: - Notifications: action

    func test_notificationStatus_offersToAllowOnlyBeforeTheAppHasAsked() {
        XCTAssertEqual(NotificationPermissionStatus.notDetermined.action, .requestPermission)
        XCTAssertEqual(NotificationPermissionStatus.denied.action, .openSettings)
        XCTAssertEqual(NotificationPermissionStatus.allowed.action, .openSettings)
        XCTAssertEqual(NotificationPermissionStatus.deliveredQuietly.action, .openSettings)
        XCTAssertNil(NotificationPermissionStatus.checking.action, "No button until the status is known")
    }

    func test_notifications_notDetermined_offersToAllow() async {
        let sut = NotificationsViewModel(authorizer: StubNotificationAuthorizer(.notDetermined))

        await sut.refresh()

        XCTAssertEqual(sut.uiState.status.action, .requestPermission)
    }

    // MARK: - Notifications: requestPermission

    func test_requestPermission_granted_registersForPushAndRefreshes() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(true))
        let sut = NotificationsViewModel(authorizer: authorizer)
        await sut.refresh()

        await sut.requestPermission()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 1)
        XCTAssertEqual(sut.uiState.status, .allowed)
        XCTAssertEqual(sut.uiState.status.action, .openSettings)
        XCTAssertFalse(sut.uiState.isRequestingPermission)
    }

    func test_requestPermission_declined_doesNotRegisterAndShowsTurnedOff() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(false))
        let sut = NotificationsViewModel(authorizer: authorizer)

        await sut.requestPermission()

        XCTAssertEqual(authorizer.requestCount, 1)
        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertEqual(sut.uiState.status, .denied)
        XCTAssertFalse(sut.uiState.isRequestingPermission)
    }

    func test_requestPermission_failure_doesNotRegisterAndRefreshes() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .failure(RequestFailed()))
        let sut = NotificationsViewModel(authorizer: authorizer)

        await sut.requestPermission()

        XCTAssertEqual(authorizer.registerCount, 0)
        XCTAssertEqual(sut.uiState.status, .notDetermined)
        XCTAssertFalse(sut.uiState.isRequestingPermission)
    }

    func test_requestPermission_isInProgressWhileThePromptIsUp() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(true))
        let sut = NotificationsViewModel(authorizer: authorizer)
        var wasInProgress: Bool?
        authorizer.onRequest = { wasInProgress = sut.uiState.isRequestingPermission }

        await sut.requestPermission()

        XCTAssertEqual(wasInProgress, true)
        XCTAssertFalse(sut.uiState.isRequestingPermission)
    }

    func test_requestPermission_whileAlreadyRequesting_doesNotAskAgain() async {
        let authorizer = StubNotificationAuthorizer(.notDetermined, answer: .success(true))
        let sut = NotificationsViewModel(
            uiState: NotificationsUiState(status: .notDetermined, isRequestingPermission: true),
            authorizer: authorizer
        )

        await sut.requestPermission()

        XCTAssertEqual(authorizer.requestCount, 0)
        XCTAssertEqual(authorizer.registerCount, 0)
    }

    func test_notificationStatus_alwaysHasTextAndASymbol() {
        let statuses: [NotificationPermissionStatus] = [.allowed, .deliveredQuietly, .denied, .notDetermined]

        for status in statuses {
            XCTAssertFalse(status.title.isEmpty)
            XCTAssertFalse(status.detail.isEmpty)
            XCTAssertFalse(status.systemImage.isEmpty)
        }
    }

    // MARK: - About

    func test_about_showsTheNameVersionAndBuild() {
        let sut = AboutViewModel(
            infoDictionary: [
                "CFBundleDisplayName": "SatStack",
                "CFBundleShortVersionString": "1.4",
                "CFBundleVersion": "202612011200"
            ],
            isMainnet: true
        )

        XCTAssertEqual(sut.uiState.appName, "SatStack")
        XCTAssertEqual(sut.uiState.version, "1.4")
        XCTAssertEqual(sut.uiState.build, "202612011200")
        XCTAssertEqual(sut.uiState.sourceCodeURL, ProjectLinks.sourceCode)
    }

    func test_about_showsTheNetworkOfTheBuild() {
        XCTAssertEqual(AboutViewModel(infoDictionary: [:], isMainnet: true).uiState.networkName, "Mainnet")
        XCTAssertEqual(AboutViewModel(infoDictionary: [:], isMainnet: false).uiState.networkName, "Signet")
    }

    func test_about_withMissingValues_usesFallbacks() {
        let sut = AboutViewModel(
            infoDictionary: ["CFBundleDisplayName": "", "CFBundleName": "SatStack"],
            isMainnet: false
        )

        XCTAssertEqual(sut.uiState.appName, "SatStack")
        XCTAssertEqual(sut.uiState.version, "—")
        XCTAssertEqual(sut.uiState.build, "—")
    }
}

private struct RequestFailed: Error {}

/// In-memory `NotificationAuthorizing`: the system prompt answers `answer`, which also
/// becomes the authorization status (as the system does), and APNs registrations are counted.
private final class StubNotificationAuthorizer: NotificationAuthorizing, @unchecked Sendable {
    private let lock = NSLock()
    private var currentStatus: UNAuthorizationStatus
    private let answer: Result<Bool, Error>
    private var requests = 0
    private var registrations = 0

    /// Runs on the main actor while the prompt is up.
    var onRequest: (@MainActor () -> Void)?

    init(_ status: UNAuthorizationStatus, answer: Result<Bool, Error> = .success(false)) {
        self.currentStatus = status
        self.answer = answer
    }

    var status: UNAuthorizationStatus {
        get { lock.withLock { currentStatus } }
        set { lock.withLock { currentStatus = newValue } }
    }

    var requestCount: Int { lock.withLock { requests } }
    var registerCount: Int { lock.withLock { registrations } }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization() async throws -> Bool {
        lock.withLock { requests += 1 }
        if let onRequest {
            await onRequest()
        }
        let granted = try answer.get()
        status = granted ? .authorized : .denied
        return granted
    }

    @MainActor
    func registerForRemoteNotifications() {
        lock.withLock { registrations += 1 }
    }
}
