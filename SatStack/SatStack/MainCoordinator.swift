import Combine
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

    /// Holds the transaction the Watching module should open. A `CurrentValueSubject`
    /// stores a new value before it notifies its subscribers (`@Published` notifies in
    /// `willSet`, before the value is stored), so a module that takes the request when
    /// it is notified reads the request it was notified of.
    private let pendingTransactionSubject = CurrentValueSubject<String?, Never>(nil)

    /// The transaction the Watching module should open, until it takes it.
    var pendingTransactionId: String? {
        pendingTransactionSubject.value
    }

    /// Emits each transaction once it is stored: the request already pending when the
    /// module subscribes (its tab is built after the request) and every later request.
    var pendingTransactionIds: AnyPublisher<String, Never> {
        pendingTransactionSubject
            .compactMap { $0 }
            .eraseToAnyPublisher()
    }

    private let tabSelection: AppTabSelection

    init(tabSelection: AppTabSelection) {
        self.tabSelection = tabSelection
    }

    func navigate(to route: AppRoute) {
        switch route {
        case .transactions(let txId):
            tabSelection.selectedTab = .watching
            pendingTransactionSubject.send(txId)
        }
    }

    /// Returns the transaction the Watching module should open and clears the request,
    /// so each request is handled once.
    func consumePendingTransaction() -> String? {
        let txId = pendingTransactionSubject.value
        if txId != nil {
            pendingTransactionSubject.send(nil)
        }
        return txId
    }
}
