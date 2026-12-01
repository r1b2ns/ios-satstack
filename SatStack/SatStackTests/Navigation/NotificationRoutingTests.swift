import SwiftUI
import XCTest
@testable import SatStack

/// Covers how a tapped notification becomes navigation: payload parsing, the
/// pending route handed to the SwiftUI layer, and the app-level coordinator.
@MainActor
final class NotificationRoutingTests: XCTestCase {

    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"

    // MARK: - Payload parsing

    func test_route_readsTransactionIdFromCustomData() {
        let userInfo: [AnyHashable: Any] = ["aps": ["alert": ["title": "Confirmed"]], "data": ["txId": Self.txId]]

        XCTAssertEqual(NotificationRouter.route(for: userInfo), .transactions(txId: Self.txId))
    }

    func test_route_readsTopLevelTransactionId() {
        let userInfo: [AnyHashable: Any] = ["aps": [:], "txId": Self.txId]

        XCTAssertEqual(NotificationRouter.route(for: userInfo), .transactions(txId: Self.txId))
    }

    func test_route_withoutTransactionId_opensTheTransactionsTab() {
        let userInfo: [AnyHashable: Any] = ["aps": ["alert": ["title": "Confirmed"]]]

        XCTAssertEqual(NotificationRouter.route(for: userInfo), .transactions(txId: nil))
    }

    func test_route_ignoresAnInvalidTransactionId() {
        let userInfo: [AnyHashable: Any] = ["data": ["txId": "not-a-txid"]]

        XCTAssertEqual(NotificationRouter.route(for: userInfo), .transactions(txId: nil))
    }

    // MARK: - NotificationRouter

    func test_router_keepsTheRouteUntilConsumed() {
        let sut = NotificationRouter()

        sut.open(.transactions(txId: Self.txId))

        XCTAssertEqual(sut.pendingRoute, .transactions(txId: Self.txId))
        XCTAssertEqual(sut.consumePendingRoute(), .transactions(txId: Self.txId))
        XCTAssertNil(sut.pendingRoute)
        XCTAssertNil(sut.consumePendingRoute())
    }

    // MARK: - MainCoordinator

    func test_mainCoordinator_transactionsRoute_selectsTheWatchingTab() {
        let tabSelection = AppTabSelection()
        let sut = MainCoordinator(tabSelection: tabSelection)

        sut.navigate(to: .transactions(txId: nil))

        XCTAssertEqual(tabSelection.selectedTab, .watching)
        XCTAssertNil(sut.pendingTransactionId)
    }

    func test_mainCoordinator_transactionRoute_leavesTheTransactionPendingForTheModule() {
        let tabSelection = AppTabSelection()
        let sut = MainCoordinator(tabSelection: tabSelection)

        sut.navigate(to: .transactions(txId: Self.txId))

        XCTAssertEqual(tabSelection.selectedTab, .watching)
        XCTAssertEqual(sut.consumePendingTransaction(), Self.txId)
        XCTAssertNil(sut.pendingTransactionId, "The request is handled once")
    }

    // MARK: - TransactionListCoordinator

    func test_transactionListCoordinator_openTransaction_showsOnlyThatTransaction() {
        let sut = TransactionListCoordinator()
        sut.path.append(TransactionListRoute.detail(txId: "other"))
        sut.presentRegisterTransaction()

        sut.openTransaction(txId: Self.txId)

        XCTAssertEqual(sut.path, NavigationPath([TransactionListRoute.detail(txId: Self.txId)]))
        XCTAssertFalse(sut.showRegisterTransaction)
    }
}
