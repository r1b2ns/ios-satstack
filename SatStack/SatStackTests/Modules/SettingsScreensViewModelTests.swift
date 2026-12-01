import UserNotifications
import XCTest
@testable import SatStack

/// Covers the view models of the About and Notifications screens of Settings.
@MainActor
final class SettingsScreensViewModelTests: XCTestCase {

    // MARK: - Notifications

    func test_notifications_startsAsChecking() {
        let sut = NotificationsViewModel(authorizationStatus: { .authorized })

        XCTAssertEqual(sut.uiState.status, .checking)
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
            let sut = NotificationsViewModel(authorizationStatus: { authorization })

            await sut.refresh()

            XCTAssertEqual(sut.uiState.status, expected, "\(authorization.rawValue)")
        }
    }

    func test_notifications_refresh_followsAChangeMadeInSettings() async {
        let authorization = AuthorizationBox(.denied)
        let sut = NotificationsViewModel(authorizationStatus: { authorization.value })
        await sut.refresh()

        authorization.value = .authorized
        await sut.refresh()

        XCTAssertEqual(sut.uiState.status, .allowed)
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

/// A mutable authorization status read by a `@Sendable` closure.
private final class AuthorizationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var status: UNAuthorizationStatus

    init(_ status: UNAuthorizationStatus) {
        self.status = status
    }

    var value: UNAuthorizationStatus {
        get { lock.withLock { status } }
        set { lock.withLock { status = newValue } }
    }
}
