import Combine
import SwiftUI
import XCTest
@testable import SatStack

/// Covers how a tapped notification becomes navigation: payload parsing, the
/// pending route handed to the SwiftUI layer, and the app-level coordinator.
@MainActor
final class NotificationRoutingTests: XCTestCase {

    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"
    private static let otherTxId = "36cee26102cd9676b9c812c7e6a4cdbf3d4b66f249be3df6765a0c3f9cc8bba7"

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

    /// The root cause of the warm-launch defect: a subscriber must read the route it
    /// is notified of, not the one stored before it.
    func test_router_storesTheRouteBeforeItNotifies() {
        let sut = NotificationRouter()
        var storedWhenNotified: [AppRoute?] = []
        let subscription = sut.pendingRoutes.sink { _ in storedWhenNotified.append(sut.pendingRoute) }

        sut.open(.transactions(txId: Self.txId))
        sut.open(.transactions(txId: Self.otherTxId))

        XCTAssertEqual(storedWhenNotified, [.transactions(txId: Self.txId), .transactions(txId: Self.otherTxId)])
        subscription.cancel()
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

    // MARK: - Tab switching

    func test_mainCoordinator_selectsTheWatchingTabFromEveryTab() {
        for start in [AppTab.home, .wallets, .watching, .settings] {
            let tabSelection = AppTabSelection()
            tabSelection.selectedTab = start
            let sut = MainCoordinator(tabSelection: tabSelection)

            sut.navigate(to: .transactions(txId: Self.txId))

            XCTAssertEqual(tabSelection.selectedTab, .watching, "From \(start)")
        }
    }

    func test_mainCoordinator_aLaterRouteReplacesThePendingTransaction() {
        let sut = MainCoordinator(tabSelection: AppTabSelection())

        sut.navigate(to: .transactions(txId: Self.txId))
        sut.navigate(to: .transactions(txId: Self.otherTxId))

        XCTAssertEqual(sut.consumePendingTransaction(), Self.otherTxId, "The latest tap wins")
        XCTAssertNil(sut.consumePendingTransaction())
    }

    func test_mainCoordinator_aRouteWithoutTransaction_dropsThePendingOne() {
        let sut = MainCoordinator(tabSelection: AppTabSelection())

        sut.navigate(to: .transactions(txId: Self.txId))
        sut.navigate(to: .transactions(txId: nil))

        XCTAssertNil(sut.pendingTransactionId)
    }

    /// A module subscribed to the coordinator must read the request it is notified of,
    /// not the one stored before it.
    func test_mainCoordinator_storesTheTransactionBeforeItNotifies() {
        let sut = MainCoordinator(tabSelection: AppTabSelection())
        var storedWhenNotified: [String?] = []
        let subscription = sut.pendingTransactionIds.sink { _ in storedWhenNotified.append(sut.pendingTransactionId) }

        sut.navigate(to: .transactions(txId: Self.txId))
        sut.navigate(to: .transactions(txId: Self.otherTxId))

        XCTAssertEqual(storedWhenNotified, [Self.txId, Self.otherTxId])
        subscription.cancel()
    }

    // MARK: - Cold launch (the tap launched the app)

    /// The app root subscribes to the router once its UI is built; a tap recorded by
    /// the app delegate before that is replayed on subscribe and handled once.
    func test_coldLaunch_appRootHandlesTheTapWhenItSubscribes() {
        let router = NotificationRouter()
        router.open(.transactions(txId: Self.txId))
        var handled: [AppRoute] = []

        let subscription = Self.subscribeAppRoot(to: router) { handled.append($0) }

        XCTAssertEqual(handled, [.transactions(txId: Self.txId)])
        XCTAssertNil(router.pendingRoute)
        subscription.cancel()
    }

    /// The whole chain on a cold launch: the app root routes the tap through
    /// MainCoordinator, and the Watching tab, built afterwards, opens the transaction.
    func test_coldLaunch_opensTheTransactionWhenTheWatchingTabIsBuilt() {
        let router = NotificationRouter()
        let tabSelection = AppTabSelection()
        let mainCoordinator = MainCoordinator(tabSelection: tabSelection)
        var openedURLs: [URL] = []
        let module = TransactionListCoordinator(openURL: { openedURLs.append($0) })
        var subscriptions = Set<AnyCancellable>()

        router.open(.transactions(txId: Self.txId))
        Self.subscribeAppRoot(to: router) { mainCoordinator.navigate(to: $0) }.store(in: &subscriptions)

        XCTAssertEqual(tabSelection.selectedTab, .watching)
        XCTAssertTrue(openedURLs.isEmpty, "The Watching tab is not built yet")

        Self.subscribeWatchingTab(to: mainCoordinator, module: module).store(in: &subscriptions)

        XCTAssertEqual(openedURLs, [NetworkConfig.transactionURL(txid: Self.txId)].compactMap { $0 })
        XCTAssertNil(mainCoordinator.pendingTransactionId)
    }

    func test_coldLaunch_aRebuiltWatchingTabDoesNotOpenTheTransactionAgain() {
        let mainCoordinator = MainCoordinator(tabSelection: AppTabSelection())
        var openedURLs: [URL] = []
        let module = TransactionListCoordinator(openURL: { openedURLs.append($0) })
        mainCoordinator.navigate(to: .transactions(txId: Self.txId))

        Self.subscribeWatchingTab(to: mainCoordinator, module: module).cancel()
        Self.subscribeWatchingTab(to: mainCoordinator, module: module).cancel()

        XCTAssertEqual(openedURLs.count, 1)
    }

    // MARK: - Warm launch (the app was running)

    func test_warmLaunch_appRootHandlesTheTapWhenItArrives() {
        let router = NotificationRouter()
        var handled: [AppRoute] = []
        let subscription = Self.subscribeAppRoot(to: router) { handled.append($0) }

        router.open(.transactions(txId: Self.txId))

        XCTAssertEqual(handled, [.transactions(txId: Self.txId)])
        XCTAssertNil(router.pendingRoute)
        subscription.cancel()
    }

    func test_warmLaunch_aBuiltWatchingTabOpensTheTransactionWhenItArrives() {
        let mainCoordinator = MainCoordinator(tabSelection: AppTabSelection())
        var openedURLs: [URL] = []
        let module = TransactionListCoordinator(openURL: { openedURLs.append($0) })
        let subscription = Self.subscribeWatchingTab(to: mainCoordinator, module: module)

        mainCoordinator.navigate(to: .transactions(txId: Self.txId))

        XCTAssertEqual(openedURLs, [NetworkConfig.transactionURL(txid: Self.txId)].compactMap { $0 })
        XCTAssertNil(mainCoordinator.pendingTransactionId)
        subscription.cancel()
    }

    /// The reported symptom: on a running app each tap opened the transaction of the
    /// tap before it. Every tap must open its own transaction, once.
    func test_warmLaunch_eachTapOpensItsOwnTransaction() {
        let router = NotificationRouter()
        let tabSelection = AppTabSelection()
        let mainCoordinator = MainCoordinator(tabSelection: tabSelection)
        var openedURLs: [URL] = []
        let module = TransactionListCoordinator(openURL: { openedURLs.append($0) })
        var subscriptions = Set<AnyCancellable>()
        Self.subscribeAppRoot(to: router) { mainCoordinator.navigate(to: $0) }.store(in: &subscriptions)
        Self.subscribeWatchingTab(to: mainCoordinator, module: module).store(in: &subscriptions)

        router.open(.transactions(txId: Self.txId))
        router.open(.transactions(txId: Self.otherTxId))

        XCTAssertEqual(tabSelection.selectedTab, .watching)
        XCTAssertEqual(
            openedURLs,
            [NetworkConfig.transactionURL(txid: Self.txId), NetworkConfig.transactionURL(txid: Self.otherTxId)].compactMap { $0 }
        )
        XCTAssertNil(router.pendingRoute)
        XCTAssertNil(mainCoordinator.pendingTransactionId)
    }

    /// SwiftUI subscribes `onReceive` again when the view is rebuilt; a handled tap
    /// must not be replayed then.
    func test_warmLaunch_aResubscribedAppRootDoesNotHandleTheTapAgain() {
        let router = NotificationRouter()
        var handled: [AppRoute] = []
        let first = Self.subscribeAppRoot(to: router) { handled.append($0) }
        router.open(.transactions(txId: Self.txId))
        first.cancel()

        Self.subscribeAppRoot(to: router) { handled.append($0) }.cancel()

        XCTAssertEqual(handled, [.transactions(txId: Self.txId)])
    }

    // MARK: - App wiring

    /// What `SatStackApp` does: on each pending route, consume it and hand it on.
    private static func subscribeAppRoot(
        to router: NotificationRouter,
        handle: @escaping (AppRoute) -> Void
    ) -> AnyCancellable {
        router.pendingRoutes.sink { _ in
            guard let route = router.consumePendingRoute() else { return }
            handle(route)
        }
    }

    /// What the Watching tab (`TransactionListEntry`) does: on each pending
    /// transaction, consume it and open it.
    private static func subscribeWatchingTab(
        to mainCoordinator: MainCoordinator,
        module: TransactionListCoordinator
    ) -> AnyCancellable {
        mainCoordinator.pendingTransactionIds.sink { _ in
            guard let txId = mainCoordinator.consumePendingTransaction() else { return }
            module.openTransaction(txId: txId)
        }
    }

    // MARK: - TransactionListCoordinator

    func test_transactionListCoordinator_openTransaction_closesTheModuleAndOpensTheExplorer() {
        var openedURLs: [URL] = []
        let sut = TransactionListCoordinator(openURL: { openedURLs.append($0) })
        sut.path.append("other screen")
        sut.presentRegisterTransaction()

        sut.openTransaction(txId: Self.txId)

        XCTAssertTrue(sut.path.isEmpty)
        XCTAssertFalse(sut.showRegisterTransaction)
        XCTAssertEqual(openedURLs, [NetworkConfig.transactionURL(txid: Self.txId)].compactMap { $0 })
        XCTAssertTrue(openedURLs.first?.absoluteString.hasSuffix("/tx/\(Self.txId)") ?? false)
    }

    func test_transactionListCoordinator_showTransaction_opensTheSameURLAsARowTap() {
        var openedURLs: [URL] = []
        let sut = TransactionListCoordinator(openURL: { openedURLs.append($0) })

        sut.showTransaction(txId: Self.txId)

        XCTAssertEqual(openedURLs, [NetworkConfig.transactionURL(txid: Self.txId)].compactMap { $0 })
        XCTAssertFalse(sut.showRegisterTransaction)
    }
}
