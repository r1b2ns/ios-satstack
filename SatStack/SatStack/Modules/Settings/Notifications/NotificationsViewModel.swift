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
}

// MARK: - UiState

struct NotificationsUiState {
    var status: NotificationPermissionStatus = .checking
}

// MARK: - Protocol

@MainActor
protocol NotificationsViewModelProtocol: ObservableObject {
    var uiState: NotificationsUiState { get set }

    /// Reads the current notification permission.
    func refresh() async
}

// MARK: - ViewModel

@MainActor
final class NotificationsViewModel: NotificationsViewModelProtocol {

    @Published var uiState: NotificationsUiState

    private let authorizationStatus: @Sendable () async -> UNAuthorizationStatus

    /// - Parameter authorizationStatus: Returns the app's current notification authorization.
    init(
        uiState: NotificationsUiState = .init(),
        authorizationStatus: @escaping @Sendable () async -> UNAuthorizationStatus = {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    ) {
        self.uiState = uiState
        self.authorizationStatus = authorizationStatus
    }

    func refresh() async {
        let status = NotificationPermissionStatus(await authorizationStatus())
        uiState.status = status
        Log.print.info("[Notifications] Authorization status: \(String(describing: status))")
    }
}
