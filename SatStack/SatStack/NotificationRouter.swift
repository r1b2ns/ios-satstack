import Combine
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
/// subscribes to `pendingRoutes` and passes each route to `MainCoordinator`. The route
/// stays pending until it is consumed, so a tap that launched the app is not lost
/// while the UI is still being built.
@MainActor
final class NotificationRouter {

    static let shared = NotificationRouter()

    /// Holds the pending route. A `CurrentValueSubject` stores a new value before it
    /// notifies its subscribers (`@Published` notifies in `willSet`, before the value
    /// is stored), so a subscriber that consumes the route when it is notified reads
    /// the route it was notified of.
    private let pendingRouteSubject = CurrentValueSubject<AppRoute?, Never>(nil)

    /// The route of the last tapped notification, until the app root consumes it.
    var pendingRoute: AppRoute? {
        pendingRouteSubject.value
    }

    /// Emits each route once it is stored: the route already pending when subscribing
    /// (a tap that launched the app) and every later tap (the app was running).
    var pendingRoutes: AnyPublisher<AppRoute, Never> {
        pendingRouteSubject
            .compactMap { $0 }
            .eraseToAnyPublisher()
    }

    func open(_ route: AppRoute) {
        pendingRouteSubject.send(route)
    }

    /// Returns the pending route and clears it, so each route is handled once.
    func consumePendingRoute() -> AppRoute? {
        let route = pendingRouteSubject.value
        if route != nil {
            pendingRouteSubject.send(nil)
        }
        return route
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
