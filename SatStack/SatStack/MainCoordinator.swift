import SwiftUI

protocol MainCoordinatorProtocol: ObservableObject {
    var path: NavigationPath { get set }
}

extension MainCoordinatorProtocol {
    func popToRoot() {
        path.removeLast(path.count)
    }
}

// MARK: - App-level routes

/// Destinations that cross module boundaries, e.g. from a tapped notification.
enum AppRoute: Equatable, Sendable {
    /// The Watching tab, opening the transaction `txId` when there is one.
    case transactions(txId: String?)
}

// MARK: - MainCoordinator

/// App-level coordinator: owns navigation between modules.
///
/// Modules never navigate to each other. A request to show something in another
/// module goes through here: the coordinator selects the module's tab and leaves the
/// request pending until that module takes it (`consumePendingTransaction()`), so it
/// also works when the module's views do not exist yet (e.g. on a cold launch).
@MainActor
final class MainCoordinator: ObservableObject {

    /// The transaction the Watching module should open, until it takes it.
    @Published private(set) var pendingTransactionId: String?

    private let tabSelection: AppTabSelection

    init(tabSelection: AppTabSelection) {
        self.tabSelection = tabSelection
    }

    func navigate(to route: AppRoute) {
        switch route {
        case .transactions(let txId):
            tabSelection.selectedTab = .watching
            pendingTransactionId = txId
        }
    }

    /// Returns the transaction the Watching module should open and clears the request.
    func consumePendingTransaction() -> String? {
        defer { pendingTransactionId = nil }
        return pendingTransactionId
    }
}
