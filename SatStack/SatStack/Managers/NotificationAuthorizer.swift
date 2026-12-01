import UIKit
import UserNotifications

// MARK: - Protocol

/// Reads and requests the app's notification permission.
///
/// Behind a protocol so a view model can be tested without the system prompt or APNs.
protocol NotificationAuthorizing: Sendable {

    /// The app's current notification authorization.
    func authorizationStatus() async -> UNAuthorizationStatus

    /// Asks for permission to show alerts, badges and sounds. The system shows its
    /// prompt only while the user has not answered it yet.
    ///
    /// - Returns: Whether notifications are allowed.
    func requestAuthorization() async throws -> Bool

    /// Registers with APNs for a device token, delivered to the app delegate.
    /// Call it once permission is granted.
    @MainActor
    func registerForRemoteNotifications()
}

// MARK: - System implementation

/// `NotificationAuthorizing` backed by `UNUserNotificationCenter` and `UIApplication`.
struct SystemNotificationAuthorizer: NotificationAuthorizing {

    /// The options the app requests wherever it asks for notification permission.
    static let options: UNAuthorizationOptions = [.alert, .badge, .sound]

    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: Self.options)
    }

    @MainActor
    func registerForRemoteNotifications() {
        UIApplication.shared.registerForRemoteNotifications()
    }
}
