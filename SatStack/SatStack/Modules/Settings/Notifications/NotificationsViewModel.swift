import Foundation
import UserNotifications

// MARK: - Model

/// The notification permission of the app, as shown on the Notifications screen.
enum NotificationPermissionStatus: Equatable {

    /// The status is being read.
    case checking

    /// Alerts, sounds and badges can reach the user (authorized or ephemeral).
    case allowed

    /// Notifications are delivered quietly to Notification Center (provisional).
    case deliveredQuietly

    /// The user turned notifications off.
    case denied

    /// The app has not asked for permission yet.
    case notDetermined

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .ephemeral: self = .allowed
        case .provisional:            self = .deliveredQuietly
        case .denied:                 self = .denied
        case .notDetermined:          self = .notDetermined
        @unknown default:             self = .notDetermined
        }
    }

    /// Short status name.
    var title: String {
        switch self {
        case .checking:         return String(localized: "Checking…")
        case .allowed:          return String(localized: "Allowed")
        case .deliveredQuietly: return String(localized: "Delivered Quietly")
        case .denied:           return String(localized: "Turned Off")
        case .notDetermined:    return String(localized: "Not Set Up")
        }
    }

    /// What the status means for watched transactions.
    var detail: String {
        switch self {
        case .checking:
            return ""
        case .allowed:
            return String(localized: "You will be alerted when a watched transaction is confirmed.")
        case .deliveredQuietly:
            return String(localized: "Alerts go to Notification Center without a sound or a banner.")
        case .denied:
            return String(localized: "Turn on notifications in Settings to be alerted when a watched transaction is confirmed.")
        case .notDetermined:
            return String(localized: "SatStack asks for permission the first time you watch a transaction.")
        }
    }

    /// SF Symbol shown with the status, so it never relies on color alone.
    var systemImage: String {
        switch self {
        case .checking:         return "ellipsis.circle"
        case .allowed:          return "bell.badge.fill"
        case .deliveredQuietly: return "bell.fill"
        case .denied:           return "bell.slash.fill"
        case .notDetermined:    return "bell"
        }
    }

    /// What the screen offers for this status, or `nil` while it is being read.
    ///
    /// Before the app has asked, the Settings app has no notification settings for
    /// it, so the screen asks for permission instead of opening them.
    var action: NotificationPermissionAction? {
        switch self {
        case .checking:                            return nil
        case .notDetermined:                       return .requestPermission
        case .allowed, .deliveredQuietly, .denied: return .openSettings
        }
    }
}

/// The button the Notifications screen shows under the status.
enum NotificationPermissionAction: Equatable {

    /// "Allow Notifications": shows the system permission prompt.
    case requestPermission

    /// "Open Notification Settings": opens the app's page in the Settings app.
    case openSettings
}

// MARK: - UiState

struct NotificationsUiState {
    var status: NotificationPermissionStatus = .checking

    /// `true` while the system permission prompt is up, so it is not asked twice.
    var isRequestingPermission = false
}

// MARK: - Protocol

@MainActor
protocol NotificationsViewModelProtocol: ObservableObject {
    var uiState: NotificationsUiState { get set }

    /// Reads the current notification permission.
    func refresh() async

    /// Asks for notification permission, registers for push notifications when it is
    /// granted, then reads the permission again.
    func requestPermission() async
}

// MARK: - ViewModel

@MainActor
final class NotificationsViewModel: NotificationsViewModelProtocol {

    @Published var uiState: NotificationsUiState

    private let authorizer: NotificationAuthorizing

    /// - Parameter authorizer: Reads and requests the app's notification permission.
    init(
        uiState: NotificationsUiState = .init(),
        authorizer: NotificationAuthorizing = SystemNotificationAuthorizer()
    ) {
        self.uiState = uiState
        self.authorizer = authorizer
    }

    func refresh() async {
        let status = NotificationPermissionStatus(await authorizer.authorizationStatus())
        uiState.status = status
        Log.print.info("[Notifications] Authorization status: \(String(describing: status))")
    }

    /// Requests permission as the rest of the app does (alerts, badges and sounds) and,
    /// when it is granted, registers with APNs so watched transactions can notify.
    func requestPermission() async {
        guard !uiState.isRequestingPermission else { return }
        uiState.isRequestingPermission = true

        do {
            let granted = try await authorizer.requestAuthorization()
            Log.print.info("[Notifications] Permission \(granted ? "granted" : "not granted")")
            if granted {
                authorizer.registerForRemoteNotifications()
            }
        } catch {
            Log.print.error("[Notifications] Permission request failed: \(error.localizedDescription)")
        }

        uiState.isRequestingPermission = false
        await refresh()
    }
}
