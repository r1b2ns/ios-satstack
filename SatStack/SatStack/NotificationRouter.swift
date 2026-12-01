import Foundation

/// Keys read from the payload of a tapped push notification.
///
/// The backend (api-mempool-monitor) puts custom values in a top-level `data`
/// dictionary next to `aps`. The transaction id key matches the `txId` field of the
/// watch API and of the Live Activity content state. A top-level `txId` is accepted too.
enum NotificationPayloadKey {
    static let customData = "data"
    static let transactionId = "txId"
}

/// Hands notification taps from the `AppDelegate` to the SwiftUI layer.
///
/// The delegate records the route of a tapped notification here; the app root
/// observes `pendingRoute` and passes it to `MainCoordinator`. The route stays
/// pending until it is consumed, so a tap that launched the app is not lost
/// while the UI is still being built.
@MainActor
final class NotificationRouter: ObservableObject {

    static let shared = NotificationRouter()

    /// The route of the last tapped notification, until the app root consumes it.
    @Published private(set) var pendingRoute: AppRoute?

    func open(_ route: AppRoute) {
        pendingRoute = route
    }

    /// Returns the pending route and clears it.
    func consumePendingRoute() -> AppRoute? {
        defer { pendingRoute = nil }
        return pendingRoute
    }

    // MARK: - Payload parsing

    /// The route for a tapped notification: the Watching tab, opening the transaction
    /// named in the payload when it carries a valid transaction id.
    nonisolated static func route(for userInfo: [AnyHashable: Any]) -> AppRoute {
        let customData = userInfo[NotificationPayloadKey.customData] as? [AnyHashable: Any]
        let txId = (customData?[NotificationPayloadKey.transactionId] ?? userInfo[NotificationPayloadKey.transactionId]) as? String
        guard let txId, isValidTransactionId(txId) else {
            return .transactions(txId: nil)
        }
        return .transactions(txId: txId)
    }

    /// A Bitcoin transaction id is a 64-character hexadecimal string.
    private nonisolated static func isValidTransactionId(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }
}
